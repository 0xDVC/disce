import AppKit
import BookKit
import SwiftUI

/// The four meanings a highlight can carry. Practice uses them later: key ideas become recall prompts,
/// questions come back as open questions, disagreements as arguments to test.
nonisolated enum Meaning: String, Codable, CaseIterable, Identifiable {
    case key, question, example, disagree

    var id: Self { self }
    var name: String {
        switch self { case .key: "Key Idea"; case .question: "Question"; case .example: "Example"; case .disagree: "Disagree" }
    }
    /// The meaning beside the words: its dot, its bar and a note's marker. One soft ink in light and dark, Books' own
    /// menu dots; the system's bright yellow and blue are for buttons and would make the list shout beside the page.
    var hex: UInt32 {
        switch self { case .key: 0xEFD039; case .question: 0x95B9FF; case .example: 0x99DC82; case .disagree: 0xFF9BB4 }
    }
    var color: Color { Color(hex: hex) }
    var nsColor: NSColor { NSColor(hex: hex) }
    /// The meaning on the page, after Books: a colour of its own for each page, not one colour made fainter. Light
    /// pages get the bright one and dark pages a deep one, so the words read through it on either; Books' yellow,
    /// blue, green and pink stand for key, question, example and disagree. Sepia is Books' own Sepia, at its 0.8.
    func ink(_ theme: ReaderSettings.Theme, dark: Bool) -> (hex: UInt32, alpha: Double) {
        let dark = dark || theme == .night
        let row: [UInt32] = switch (theme, dark) {
        case (_, true): [0x886000, 0x2C5096, 0x2D6810, 0x833859]
        case (.sepia, false): [0xF7D83E, 0x93B7FC, 0x95D67F, 0xF796AF]
        default: [0xFFDC00, 0x8DB9FF, 0x83DF76, 0xFF94B4]
        }
        let i = Self.allCases.firstIndex(of: self)!
        return (row[i], theme == .sepia && !dark ? 0.8 : 1)
    }
    func inkColor(_ theme: ReaderSettings.Theme, dark: Bool) -> NSColor {
        let (hex, alpha) = ink(theme, dark: dark)
        return NSColor(hex: hex, alpha: alpha)
    }
    /// Turns the note into a self-explanation question.
    var prompt: String {
        switch self {
        case .key: "Why does this matter to you?"
        case .question: "What don\u{2019}t you understand yet?"
        case .example: "What is this an example of?"
        case .disagree: "Where do you think it\u{2019}s wrong?"
        }
    }
}

/// A figure opened from the page: its image, its caption and where it sat on the page.
struct Figure: Identifiable, Equatable {
    let id = UUID()
    let image: NSImage
    let caption: String
    let from: CGRect
    /// Sharp at any size, as a PDF's drawing is; a picture, a book's own or a photo set into a PDF, blurs past twice
    /// its size.
    var scalable = false
    /// A book's drawing, whose ink may have no ground of its own: `lines` when it is only lines and shapes. On a dark
    /// page it is shown as the page shows it, the lines turned light or the rest on a light ground.
    var drawing: Drawing?
    enum Drawing { case lines, other }
    /// What a highlight of it lies on, for its right-click menu: its caption, or its own place when it has none.
    let words: PageSelection
    static func == (a: Figure, b: Figure) -> Bool { a.id == b.id }
}

nonisolated struct Bookmark: Codable, Identifiable, Hashable, Placed {
    var id = UUID()
    var spine: Int
    var offset: Int
    var page: String?
    var chapter: String
    var created = Date()
    /// The first words on the page and the text just before them, to find the place again if the offset drifts.
    var quote: String?
    var prefix: String?
}

extension Bookmark {
    /// The page's first words as its row in the list shows them, under the chapter's name. From the first whole word:
    /// a page can open on the second half of a word hyphenated across the turn, which shows as lower-case letters
    /// straight after the letters before it. (A paragraph after a heading can follow a letter too, with no space
    /// between the blocks, but it opens on a capital.) And after the chapter's heading, when the page opens on it:
    /// the row said the chapter's name twice.
    var opening: String? {
        guard var q = quote.map(squash), !q.isEmpty else { return nil }
        if prefix?.last?.isLetter == true, q.first?.isLowercase == true, let space = q.firstIndex(of: " ") {
            q = String(q[q.index(after: space)...])
        }
        // The heading is matched by its letters and digits alone: the page sets it in its own case and breaks.
        let title = chapter.lowercased().filter { $0.isLetter || $0.isNumber }
        var seen = "", i = q.startIndex
        while !title.isEmpty, i < q.endIndex, seen != title {
            let c = q[i]
            if c.isLetter || c.isNumber {
                seen += c.lowercased()
                guard title.hasPrefix(seen) else { return q }
            }
            i = q.index(after: i)
        }
        guard !title.isEmpty, title.hasPrefix(seen), !seen.isEmpty else { return q }
        // Only the heading, or the start of it: nothing else to tell the mark apart by. What's left is a few words, cut
        // off where the saved ones stop, often inside a word, so it says it goes on.
        let rest = q[i...].drop { $0.isWhitespace || ".:;,\u{2014}-".contains($0) }
        return rest.isEmpty ? nil : rest.trimmingCharacters(in: .whitespaces) + "\u{2026}"
    }
}

nonisolated struct Highlight: Codable, Identifiable, Hashable {
    var id = UUID()
    var spine: Int
    var start: Int
    var end: Int
    /// The page a PDF highlight ends on, when it runs over a page break.
    var endSpine: Int?
    var text: String
    var meaning: Meaning
    var note = ""
    var created = Date()
    /// The text just before and after the words, so they can be found again if their offset drifts.
    var prefix: String?
    var suffix: String?
    /// The figure a highlight of its caption stands for: in a book, the picture's path in it; in a PDF, "pdf" and the
    /// figure's area on its page. Ask shows the model the figure itself.
    var figure: String?
    /// A book's printed page the words were on when highlighted, for the list; a PDF's comes from its page.
    var page: String?

    /// The page it ends on: its own, unless it runs over a page break.
    var lastSpine: Int { endSpine ?? spine }
    var position: Position { Position(spine: spine, offset: start) }

    /// A figure with no caption, highlighted itself: it covers no words of the book, and `text` only names it in the
    /// list and on its card.
    var wordless: Bool { figure != nil && start == end && endSpine == nil }

    /// Reading order: where the highlight starts in the book. Of two that start together, the longer comes first, so a
    /// highlight always comes before those kept inside it.
    static func inBook(_ a: Highlight, _ b: Highlight) -> Bool {
        (a.spine, a.start, -b.lastSpine, -b.end) < (b.spine, b.start, -a.lastSpine, -a.end)
    }

    /// Whether `inner` is kept inside this one: its words are among this one's, and it means something else, such as
    /// the key ideas he found in a passage he marked as a question.
    func holds(_ inner: Highlight) -> Bool {
        guard !wordless, !inner.wordless, meaning != inner.meaning else { return false }
        let from = (spine, start), to = (lastSpine, end), a = (inner.spine, inner.start), b = (inner.lastSpine, inner.end)
        return from <= a && b <= to && (from != a || b != to)
    }

    /// This highlight's stretches outside the ones it holds, which are drawn in their own colours, not over this one.
    func around(_ all: [Highlight]) -> [Highlight] {
        var out: [Highlight] = [], from = (spine, start)
        let to = (lastSpine, end)
        func piece(_ b: (Int, Int)) {
            guard from < b else { return }
            var h = self
            (h.spine, h.start, h.end) = (from.0, from.1, b.1)
            h.endSpine = b.0 == from.0 ? nil : b.0
            out.append(h)
        }
        for h in all.filter(holds).sorted(by: Self.inBook) {
            piece((h.spine, h.start))
            let after = (h.lastSpine, h.end)
            if after > from { from = after }
        }
        piece(to)
        return out
    }
}

nonisolated struct PageSelection: Equatable {
    var text: String
    var start: Int
    var end: Int
    var rect: CGRect
    /// A PDF selection's first and last page; an EPUB selection is always in the open spine file.
    var spine: Int?
    var endSpine: Int?
    var prefix: String?
    var suffix: String?
    /// The figure whose caption these words are, when they came from a figure's menu.
    var figure: String?
    /// The printed page a book's words start on.
    var page: String?
}

struct MarkRef: Identifiable, Hashable { let id: UUID }

/// A Show Me figure's mark on a PDF page: its centre, in the page's own coordinates.
struct ShowMark: Identifiable, Equatable {
    let id: String
    let title: String
    let page: Int
    let at: CGPoint
    /// Its figure is still being made: greyed, and nothing opens.
    var coming = false
}

/// Which words a capsule belongs to, by where they start, so a selection somewhere else brings a new capsule.
struct PageSelectionKey: Hashable {
    let spine: Int?, start: Int
    init(_ s: PageSelection) { spine = s.spine; start = s.start }
}
