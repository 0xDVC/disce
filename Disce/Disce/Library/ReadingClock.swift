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

    /// The spell under way, and when he last gave a sign of being there.
    private var going: (spell: Spell, last: Date)?
    var spell: Spell? { going?.spell }

    /// The page moved at `t`. Returns the spell that ended while the reader was away, if one did.
    mutating func tick(_ t: Date) -> Spell? {
        guard var g = going else {
            going = (Spell(start: t, seconds: 0), t)
            return nil
        }
        // Activity is reported as when it happened, which can be before the last tick: nothing new.
        guard t > g.last else { return nil }
        guard t.timeIntervalSince(g.last) <= Self.idle else {
            going = (Spell(start: t, seconds: 0), t)
            return g.spell
        }
        g.spell.seconds += t.timeIntervalSince(g.last)
        g.last = t
        going = g
        return nil
    }

    /// The window went to the back, or the book closed, at `t`.
    mutating func stop(_ t: Date) -> Spell? {
        guard var s = going?.spell, let last = going?.last else { return nil }
        s.seconds += min(max(0, t.timeIntervalSince(last)), Self.idle)
        going = nil
        return s
    }
}
