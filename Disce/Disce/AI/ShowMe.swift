import Foundation

/// A Show Me figure: a small working model of the mechanism a section is about, written by the model ahead of his
/// reading, at his level, and run by code before it was saved. Its mark sits after the sentence where the book
/// has finished explaining the mechanism, so the figure is offered once he has read what it asks about.
nonisolated struct ShowMe: Codable, Hashable, Sendable, Identifiable, Placed {
    /// A sentence of the book and where it is, counted the way the reader script counts (a PDF: in its page's text).
    nonisolated struct Spot: Codable, Hashable, Sendable, Placed {
        let text: String
        let spine: Int
        let offset: Int
        let length: Int
    }

    let id: String
    let title: String
    let mechanism: String
    /// The first sentence of the paragraph where the mechanism starts.
    let opens: String
    let spine: Int
    let offset: Int
    let length: Int
    /// The sentence the book's account of the mechanism ends on, which the mark sits after. Older figures have none,
    /// and keep their mark after `opens`.
    var after: Spot? = nil
    /// The book's sentence the figure shows at work, where it is, and its printed page.
    let quote: String
    let quoteSpine: Int
    let quoteOffset: Int
    let page: String?
    let section: String
    /// How hard its question was pitched: 0 new, 1 has the idea, 2 has the book's terms.
    let level: Int
    /// The body of a function of the parts library that returns the figure object `DisceFigure.mount` runs.
    var script: String

    var mark: Spot { after ?? Spot(text: opens, spine: spine, offset: offset, length: length) }
}
