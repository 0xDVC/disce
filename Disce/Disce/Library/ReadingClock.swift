import Foundation

/// Counts reading time the way a person would: only while the book's window is in front and he is there, turning
/// pages or touching the mouse, trackpad or keys. Each sign of him adds the time since the last one, up to three minutes; a longer gap means the reader was away, so it
/// ends the spell without crediting the gap. Losing the window credits the time since the last movement, up to the
/// same three minutes, since the last page was still being read.
nonisolated struct ReadingClock {
    static let idle: TimeInterval = 180

    struct Spell: Equatable {
        var start: Date
        var seconds: TimeInterval
    }

    private(set) var spell: Spell?
    private var last: Date?

    /// The page moved at `t`. Returns the spell that ended while the reader was away, if one did.
    mutating func tick(_ t: Date) -> Spell? {
        // Activity is reported as when it happened, which can be before the last tick: nothing new.
        if let l = last, spell != nil, t <= l { return nil }
        if let l = last, spell != nil, t.timeIntervalSince(l) <= Self.idle {
            spell!.seconds += max(0, t.timeIntervalSince(l))
            last = t
            return nil
        }
        let ended = spell
        spell = Spell(start: t, seconds: 0)
        last = t
        return ended
    }

    /// The window went to the back, or the book closed, at `t`.
    mutating func stop(_ t: Date) -> Spell? {
        guard var s = spell, let l = last else { return nil }
        s.seconds += min(max(0, t.timeIntervalSince(l)), Self.idle)
        spell = nil
        last = nil
        return s
    }
}
