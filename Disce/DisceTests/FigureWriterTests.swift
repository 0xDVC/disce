import Foundation
import Testing
@testable import Disce

/// Stands in for the network: passes the account check, then answers each message with the next of `replies`, and
/// tells `onMessage` how many messages have been sent, so a test can close the reader while a request is out.
private actor Scripted: Transport {
    private var replies: [Data]
    private let onMessage: @Sendable (Int) -> Void
    private(set) var messages = 0

    init(_ replies: [Data], onMessage: @escaping @Sendable (Int) -> Void = { _ in }) {
        self.replies = replies
        self.onMessage = onMessage
    }

    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let response = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil,
                                       headerFields: ["anthropic-organization-id": "org-zdr"])!
        guard request.url!.path != "/v1/models" else { return (try JSONSerialization.data(withJSONObject: ["data": []]), response) }
        messages += 1
        onMessage(messages)
        let text = String(decoding: replies.isEmpty ? Data("{}".utf8) : replies.removeFirst(), as: UTF8.self)
        return (try JSONSerialization.data(withJSONObject: ["content": [["type": "text", "text": text]]]), response)
    }
}

/// Closing a reader window stops Show Me asking for more figures for it, whatever the writer is doing at the time.
@MainActor struct FigureWriterTests {
    private nonisolated static let opens = "When a loss is detected, the sender halves its congestion window."
    private nonisolated static let section = [
        Passage(spine: 4, start: 0, text: "TCP\u{2019}s sender watches for loss. " + opens + " It then grows the window again, "
                + "one segment per round trip, until the next loss. The rate traces a saw: a slow climb, then a sudden drop.",
                chapter: "3.7 TCP Congestion Control", chapterKey: 9, page: "264"),
        Passage(spine: 4, start: 300, text: "Nothing else about the connection changes while this goes on, and the receiver "
                + "never learns the window's size: only the sender keeps it.",
                chapter: "3.7 TCP Congestion Control", chapterKey: 9, page: "265"),
    ]

    /// One pick planned, then a figure the check fails (its title is too long), so the writer would ask for a rewrite.
    private static func replies() -> [Data] {
        let broken = FigureKit.example("caravan")
            .replacingOccurrences(of: "title: 'The caravan',", with: "title: 'The caravan of ten cars on the road',")
        let replies: [[String: Any]] = [
            ["figures": [["mechanism": "Halving on loss", "opens": opens, "shape": "stepped", "changes": "When a loss happens"]]],
            ["title": "Halving on loss", "quote": opens, "script": broken],
            ["title": "Halving on loss", "quote": opens, "script": broken],
        ]
        return replies.map { try! JSONSerialization.data(withJSONObject: $0) }
    }

    private static func writer(_ transport: Scripted) -> (FigureWriter, URL) {
        let folder = URL.temporaryDirectory.appending(path: UUID().uuidString)
        let gateway = Gateway(config: ModelConfig(key: "sk-test", zeroRetentionOrg: "org-zdr"), transport: transport)
        return (FigureWriter(gateway: gateway, folder: folder, isOn: { true }), folder)
    }

    @Test func `an open reader plans, writes, and rewrites a figure that fails the check`() async throws {
        let transport = Scripted(Self.replies())
        let (writer, folder) = Self.writer(transport)
        let reader = FigureWriter.Closing()
        await writer.prepare(.init(book: "b", level: 1, reader: reader) { Chunk.cut(Self.section) })

        #expect(await transport.messages == 3)
        let saved = try #require(FigureWriter.load(folder, book: "b").values.first)
        #expect(saved.picks.count == 1 && saved.left.isEmpty && saved.failed.count == 1)
    }

    @Test func `closing while the book is being cut into sections sends nothing`() async {
        let transport = Scripted(Self.replies())
        let (writer, folder) = Self.writer(transport)
        let reader = FigureWriter.Closing()
        // The window closes while the writer is busy cutting the book, before it has asked for anything.
        await writer.prepare(.init(book: "b", level: 1, reader: reader) {
            reader.close()
            return Chunk.cut(Self.section)
        })

        #expect(await transport.messages == 0)
        #expect(FigureWriter.load(folder, book: "b").isEmpty)
    }

    @Test func `closing while a figure is being written sends no rewrite, and leaves the figure to write again`() async throws {
        let reader = FigureWriter.Closing()
        // The window closes once the figure's request is out.
        let transport = Scripted(Self.replies()) { if $0 == 2 { reader.close() } }
        let (writer, folder) = Self.writer(transport)
        await writer.prepare(.init(book: "b", level: 1, reader: reader) { Chunk.cut(Self.section) })

        #expect(await transport.messages == 2)
        let saved = try #require(FigureWriter.load(folder, book: "b").values.first)
        #expect(saved.figures.isEmpty && saved.failed.isEmpty && saved.left.count == 1)
    }

    @Test func `a reader closed before it asks sends nothing`() async {
        let transport = Scripted(Self.replies())
        let (writer, _) = Self.writer(transport)
        let reader = FigureWriter.Closing()
        reader.close()
        await writer.prepare(.init(book: "b", level: 1, reader: reader) { Chunk.cut(Self.section) })
        #expect(await transport.messages == 0)
    }
}
