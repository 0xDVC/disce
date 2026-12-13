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
    /// For a PDF spell logged without its pages' characters (before 12 December): under this many seconds a page
    /// on average is skimming. It was ten, which let a skim through Inference Engineering's first chapter count as
    /// reading it, though its pages hold about 1,500 characters, 25 seconds at the fastest.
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

    /// Whether a spell of real reading passed over this place.
    func has(_ p: Position) -> Bool {
        spells.contains { s in
            if pdf { return (s.from.spine...s.to.spine).contains(p.spine) }
            let after = (p.spine, p.offset) >= (s.from.spine, s.from.offset)
            let before = (p.spine, p.offset) <= (s.to.spine, s.to.offset + Self.page)
            return after && before
        }
    }
}
