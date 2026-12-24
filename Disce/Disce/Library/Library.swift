import AppKit
import CryptoKit
import Foundation
import Observation
import PDFKit
import SwiftUI

/// Where the reader is in a book: a spine file and a character offset in it (EPUB), or a page index (PDF, offset 0).
nonisolated struct Position: Codable, Hashable, Comparable, Sendable {
    var spine: Int
    var offset: Int

    /// Reading order.
    static func < (a: Position, b: Position) -> Bool { (a.spine, a.offset) < (b.spine, b.offset) }
}

/// Something that sits at one place in a book: a card, a bookmark, a figure.
nonisolated protocol Placed {
    var spine: Int { get }
    var offset: Int { get }
}

nonisolated extension Placed {
    var position: Position { Position(spine: spine, offset: offset) }
}

nonisolated extension Sequence where Element: Placed {
    func inReadingOrder() -> [Element] { sorted { $0.position < $1.position } }
}

nonisolated struct BookRecord: Codable, Identifiable, Hashable {
    enum Kind: String, Codable { case epub, pdf }

    /// The first 16 hex digits of the file's SHA-256, so the same file always opens the same book.
    let id: String
    var title: String
    var author: String
    let kind: Kind
    let file: String
    var cover: String?
    var added: Date
    var opened: Date?
    var position: Position?
    /// How far through the book his place is, 0 to 1: where the library says what he has read.
    var progress: Double?
    /// When he finished it: on reaching the last page, or when he marked it, since a paper read up to its
    /// references is finished long before its last page.
    var finished: Date?
}

nonisolated enum ImportError: LocalizedError, Equatable {
    case locked
    case password
    case scanned
    case unsupported(String)
    case damaged

    var errorDescription: String? {
        switch self {
        case .locked: "This book is locked by its store and can\u{2019}t be opened here."
        case .password: "This PDF is locked with a password, so it can\u{2019}t be opened here yet."
        case .scanned: "This PDF is scanned pages with no text, so it can\u{2019}t be read here yet."
        case .unsupported(let name): "\u{201C}\(name)\u{201D} isn\u{2019}t an EPUB or a PDF."
        case .damaged: "This file is damaged and can\u{2019}t be opened."
        }
    }
}

/// The local library: every book is copied into Application Support and listed in one JSON index.
@Observable
final class Library {
    static let shared = Library()

    private(set) var books: [BookRecord] = []
    var error: String?
    /// Files being read in the background right now.
    private(set) var importing = 0

    /// Opens a book's window. Set by whichever window appears first; book IDs that arrive earlier wait in `pending`.
    var opener: ((String) -> Void)? {
        didSet { flush() }
    }
    private var pending: [String] = []

    let root: URL
    private var index: URL { root.appending(path: "library.json") }

    /// Where the library lives. In a debug build, `-DisceFixture worst` (or `one`, `huge`, `empty`) opens a separate
    /// library of fixture books instead, to see every screen with the worst realistic data. Release builds ignore it.
    static var defaultRoot: URL {
        #if DEBUG
        if let f = UserDefaults.standard.string(forKey: "DisceFixture"), !f.isEmpty {
            return URL.applicationSupportDirectory.appending(path: "Disce Fixtures").appending(path: f)
        }
        #endif
        return URL.applicationSupportDirectory.appending(path: "Disce")
    }

    init(root: URL = Library.defaultRoot) {
        self.root = root
        try? FileManager.default.createDirectory(at: root.appending(path: "Books"), withIntermediateDirectories: true)
        try? FileManager.default.createDirectory(at: root.appending(path: "Covers"), withIntermediateDirectories: true)
        try? FileManager.default.createDirectory(at: root.appending(path: "Index"), withIntermediateDirectories: true)
        if let data = try? Data(contentsOf: index), let saved = try? JSONDecoder().decode([BookRecord].self, from: data) {
            books = saved
        }
        // Once per library, books at their last page get a finished date, so one he later puts back among those
        // he's reading stays there.
        let dated = "Disce.finishedDated.\(root.path)"
        if !UserDefaults.standard.bool(forKey: dated) {
            for i in books.indices where books[i].finished == nil && (books[i].progress ?? 0) >= 1 {
                books[i].finished = books[i].opened ?? books[i].added
            }
            UserDefaults.standard.set(true, forKey: dated)
            save()
        }
        // Undo for a removal lasts until Disce quits.
        try? FileManager.default.removeItem(at: root.appending(path: "Removed"))
        // An index outlives its book only if the app quit mid-removal or mid-build; clear those out.
        let keep = Set(books.map { "\($0.id).sqlite" })
        for f in (try? FileManager.default.contentsOfDirectory(at: root.appending(path: "Index"), includingPropertiesForKeys: nil)) ?? []
        where !keep.contains(f.lastPathComponent) {
            try? FileManager.default.removeItem(at: f)
        }
    }

    /// The one import path behind drag and drop, Open With, and File > Open. Each file is read, checked and copied
    /// in the background, so a large book never stops the window; it opens once it's in.
    func add(_ urls: [URL]) {
        for url in urls {
            importing += 1
            Task {
                defer { importing -= 1 }
                do {
                    let record = try await importFile(url)
                    pending.append(record.id)
                    flush()
                } catch {
                    // Several files can fail at once: each says which it was, and none hides another.
                    let why = (error as? LocalizedError)?.errorDescription ?? ImportError.damaged.errorDescription ?? ""
                    let name = url.lastPathComponent
                    let line = why.contains(name) ? why : "\u{201C}\(name)\u{201D}: \(why)"
                    if self.error?.components(separatedBy: "\n").contains(line) != true {
                        self.error = [self.error, line].compactMap { $0 }.joined(separator: "\n")
                    }
                }
            }
        }
    }

    func record(_ id: String) -> BookRecord? { books.first { $0.id == id } }
    func fileURL(_ r: BookRecord) -> URL { root.appending(path: "Books").appending(path: r.file) }
    func coverURL(_ r: BookRecord) -> URL? { r.cover.map { root.appending(path: "Covers").appending(path: $0) } }
    /// Where each book's highlights, notes and talks are kept (`BookNotes`).
    var notesFolder: URL { root.appending(path: "Marks") }
    /// A book's saved search index. It lives as long as the book is in the library.
    func indexURL(_ r: BookRecord) -> URL { root.appending(path: "Index").appending(path: "\(r.id).sqlite") }

    func setPosition(_ id: String, _ position: Position, progress: Double? = nil) {
        guard let i = books.firstIndex(where: { $0.id == id }),
              books[i].position != position || (progress != nil && books[i].progress != progress) else { return }
        books[i].position = position
        if let progress { books[i].progress = min(1, max(0, progress)) }
        if (progress ?? 0) >= 1, books[i].finished == nil { books[i].finished = .now }
        save()
    }

    /// The book whose name is being changed: Rename… in its menu sets it, and the library window asks for the name.
    var renaming: String?

    /// A book's name as he gives it, such as for a PDF with a junk title (\u{201C}true\u{201D}) and nothing better in
    /// the file. Blank leaves it as it was.
    func rename(_ id: String, to title: String) {
        // A title copied from a web page can bring line breaks; a title is one line, so they become spaces.
        let t = title.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        guard !t.isEmpty, let i = books.firstIndex(where: { $0.id == id }), books[i].title != t else { return }
        books[i].title = t
        save()
    }

    func setFinished(_ id: String, _ on: Bool) {
        guard let i = books.firstIndex(where: { $0.id == id }), (books[i].finished != nil) != on else { return }
        books[i].finished = on ? .now : nil
        save()
    }

    func markOpened(_ id: String) {
        guard let i = books.firstIndex(where: { $0.id == id }) else { return }
        books[i].opened = .now
        save()
    }

    /// The book removed last, set aside until the next removal or launch, so Undo can put it back as it was.
    private(set) var removed: BookRecord?
    private var aside: URL { root.appending(path: "Removed") }

    /// Takes a book off the shelf without asking: Undo, not a confirmation, catches a slip.
    func remove(_ id: String) {
        guard let r = record(id) else { return }
        try? FileManager.default.removeItem(at: aside)
        try? FileManager.default.createDirectory(at: aside, withIntermediateDirectories: true)
        for url in files(r) { try? FileManager.default.moveItem(at: url, to: aside.appending(path: url.lastPathComponent)) }
        books.removeAll { $0.id == id }
        removed = r
        save()
    }

    /// Puts the book removed last back, with its file, cover and search index.
    func restore() {
        guard let r = removed else { return }
        for url in files(r) { try? FileManager.default.moveItem(at: aside.appending(path: url.lastPathComponent), to: url) }
        try? FileManager.default.removeItem(at: aside)
        books.append(r)
        removed = nil
        save()
    }

    private func files(_ r: BookRecord) -> [URL] { [fileURL(r), indexURL(r)] + [coverURL(r)].compactMap { $0 } }

    // MARK: - Import

    func importFile(_ url: URL) async throws -> BookRecord {
        // The book set aside by the last removal counts as known, so adding it again doesn't copy it in afresh.
        let root = root, known = Set(books.map(\.id) + [removed?.id].compactMap { $0 })
        let (id, made, passages) = try await Task.detached(priority: .userInitiated) {
            try Self.prepare(url, root: root, known: known)
        }.value
        // Added again after a removal, it comes back as Undo would bring it: where he was reading, and only once.
        if id == removed?.id { restore() }
        guard var record = made else {
            // A PDF already in the library under a junk title ("true") takes its file's name, as Books does.
            if let r = self.record(id), r.kind == .pdf, Self.junk(r.title) {
                rename(id, to: url.deletingPathExtension().lastPathComponent)
            }
            return self.record(id)!
        }
        if let existing = self.record(id) { return existing }
        record.added = .now
        // The new cover grows into the grid and the others make room (LibraryView gives the tile its transition).
        withAnimation(.spring(duration: 0.4, bounce: 0.2)) { books.insert(record, at: 0) }
        save()
        // Index the book now, in the background, so its first search is instant.
        let indexURL = indexURL(record)
        Task.detached(priority: .utility) { SearchIndex.save(to: indexURL, passages) }
        return record
    }

    nonisolated static func junk(_ title: String) -> Bool {
        let t = title.trimmingCharacters(in: .whitespaces).lowercased()
        return t.count < 3 || ["true", "false", "untitled", "null"].contains(t) || t.hasPrefix("microsoft word")
    }

    /// Reads a file, works out what book it is and copies it and its cover into the library folder, off the main
    /// thread. A book already in the library (`known`) comes back as its ID alone.
    nonisolated private static func prepare(_ url: URL, root: URL, known: Set<String>) throws
        -> (String, BookRecord?, @Sendable () -> [Passage]) {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let data: Data
        do { data = try Data(contentsOf: url) } catch { throw ImportError.damaged }

        let id = SHA256.hash(data: data).prefix(8).map { String(format: "%02x", $0) }.joined()
        if known.contains(id) { return (id, nil, { [] }) }

        let isPDF = data.starts(with: Array("%PDF".utf8))
        let isZip = data.starts(with: [0x50, 0x4B, 0x03, 0x04])
        let name = url.deletingPathExtension().lastPathComponent
        var record: BookRecord
        var coverData: (Data, String)?

        var passages: @Sendable () -> [Passage] = { [] }
        if isZip || url.pathExtension.lowercased() == "epub" {
            let book: EPUBBook
            do { book = try EPUBBook(data: data) } catch EPUBBook.Failure.locked { throw ImportError.locked } catch {
                throw isZip ? ImportError.damaged : ImportError.unsupported(url.lastPathComponent)
            }
            passages = { book.passages() }
            record = BookRecord(id: id, title: book.title, author: book.author, kind: .epub, file: "\(id).epub", added: .now)
            if let path = book.coverPath, let image = book.data(path) {
                coverData = (image, (path as NSString).pathExtension.lowercased())
            }
        } else if isPDF {
            guard let doc = PDFDocument(data: data) else { throw ImportError.damaged }
            // A locked PDF shows no text until it's unlocked, so it would pass for scanned pages.
            if doc.isLocked { throw ImportError.password }
            let sample = (0..<min(doc.pageCount, 8)).compactMap { doc.page(at: $0)?.string }.joined()
            if sample.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { throw ImportError.scanned }
            let attrs = doc.documentAttributes ?? [:]
            // Some PDFs carry junk for a title ("true", "Untitled", "Microsoft Word - ch1.doc"); the file's name says more.
            let given = (attrs[PDFDocumentAttribute.titleAttribute] as? String)?.split(whereSeparator: \.isWhitespace).joined(separator: " ") ?? ""
            let title = junk(given) ? name : given
            passages = { PDFDocument(data: data).map { pdfPassages($0, title: title) } ?? [] }
            record = BookRecord(id: id, title: title, author: attrs[PDFDocumentAttribute.authorAttribute] as? String ?? "",
                                kind: .pdf, file: "\(id).pdf", added: .now)
            if let page = doc.page(at: 0) {
                // The page as a viewer shows it: the crop box, not the printer's sheet with its trim marks and stamps.
                let thumb = page.thumbnail(of: CGSize(width: 400, height: 600), for: .cropBox)
                if let tiff = thumb.tiffRepresentation, let png = NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:]) {
                    coverData = (png, "png")
                }
            }
        } else {
            throw ImportError.unsupported(url.lastPathComponent)
        }

        try data.write(to: root.appending(path: "Books").appending(path: record.file))
        if let (image, ext) = coverData {
            let file = "\(id).\(ext.isEmpty ? "jpg" : ext)"
            try? image.write(to: root.appending(path: "Covers").appending(path: file))
            record.cover = file
        }
        return (id, record, passages)
    }

    private func flush() {
        guard let opener, !pending.isEmpty else { return }
        let ids = pending
        pending.removeAll()
        ids.forEach(opener)
    }

    private func save() {
        guard let data = try? JSONEncoder().encode(books) else { return }
        try? data.write(to: index, options: .atomic)
    }
}
