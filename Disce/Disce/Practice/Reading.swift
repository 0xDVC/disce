import BookKit
import Foundation

/// What he has really read of a book, from the spells of reading in the event log. Practice asks only about these
/// places: a question on a passage he never read has no answer he can reason towards, only a guess.
nonisolated struct Reading: Sendable {
    struct Spell: Sendable {
        let from: Position
        let to: Position
        let seconds: Double
        /// When it began: a chapter set aside is read again only by spells after it.
        var at = Date.distantPast
        /// For a PDF: the characters on the pages it covered, which says how long reading them takes.
        var chars: Int?
    }

    /// A page of an EPUB holds about this many characters: a spell's last position is where its last page starts.
    static let page = 2_500
    /// Faster than this is turning pages, not reading them: about 600 words a minute, past which comprehension
    /// falls away (Rayner et al., 2016).
    static let fastest = 60.0  // characters a second
    /// For a PDF spell logged without its pages' characters: under this many seconds a page on average is skimming.
    /// A page holds about 1,500 characters, 25 seconds at the fastest.
    static let pdfSecondsPerPage = 20.0
    /// For an EPUB spell that crosses files, which can't be measured in characters: seconds per file crossed.
    static let secondsPerFile = 30.0

    private let spells: [Spell]
    private let pdf: Bool

    /// `paced` false keeps every spell, read or skimmed: the places he has passed over at all.
    init(_ spells: [Spell], pdf: Bool, paced: Bool = true) {
        self.pdf = pdf
        self.spells = paced ? spells.filter { Self.read($0, pdf: pdf) } : spells
    }

    /// Whether a spell was reading, at a pace a person reads, rather than turning pages.
    static func read(_ s: Spell, pdf: Bool) -> Bool {
        guard s.from.spine <= s.to.spine else { return false }
        if pdf, let chars = s.chars { return Double(chars) / max(s.seconds, 1) <= fastest }
        if pdf { return s.seconds >= pdfSecondsPerPage * Double(s.to.spine - s.from.spine + 1) }
        if s.from.spine == s.to.spine {
            return Double(max(0, s.to.offset - s.from.offset) + page) / max(s.seconds, 1) <= fastest
        }
        return s.seconds >= secondsPerFile * Double(s.to.spine - s.from.spine + 1)
    }

    /// How much of a book he has really read, 0 to 1, by its words, leaving out its contents, notes, references and
    /// index. A spell counts for no more than could be read in its time: an hour's reading that ends in flicking to
    /// the last page is one spell, slow enough on the whole to pass for reading.
    static func share(of passages: [Passage], _ spells: [Spell], pdf: Bool) -> Double {
        let body = passages.filter { !SearchIndex.isApparatus($0.chapter) }
        let sizes = body.map { Double($0.text.utf16.count) }
        let total = sizes.reduce(0, +)
        guard total > 0 else { return 0 }
        let over = spells.filter { read($0, pdf: pdf) }.map { s in
            let r = Reading([s], pdf: pdf)
            let at = body.indices.filter { r.has(Position(spine: body[$0].spine, offset: body[$0].start)) }
            return (at: at, could: s.seconds * fastest, pace: at.reduce(0) { $0 + sizes[$1] } / max(s.seconds, 1))
        }
        // The slowest first, so words both read and flicked over count as read.
        var counted = Set<Int>(), got = 0.0
        for s in over.sorted(by: { $0.pace < $1.pace }) {
            let new = s.at.filter { counted.insert($0).inserted }
            got += min(new.reduce(0) { $0 + sizes[$1] }, s.could)
        }
        return got / total
    }

    func has(_ p: Position) -> Bool {
        spells.contains { s in
            // Paging back ends a spell before it starts, and a range that runs backwards would stop the app.
            if pdf { return (min(s.from.spine, s.to.spine)...max(s.from.spine, s.to.spine)).contains(p.spine) }
            return p >= s.from && p <= Position(spine: s.to.spine, offset: s.to.offset + Self.page)
        }
    }
}
