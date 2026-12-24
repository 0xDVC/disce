import BookKit
import Foundation

/// The checks every model reply passes before Disce believes it. No model judges another model.
nonisolated enum Grounding {
    /// A quote must be at least this many words, so a stray \u{201C}the\u{201D} can't pass as evidence.
    static let fewestWords = 3

    /// The book's typography and the model's differ (curly quotes, dashes, line breaks), not its words.
    static func normalize(_ s: String) -> String {
        var t = s.lowercased()
        for (a, b) in [("\u{2018}", "'"), ("\u{2019}", "'"), ("\u{201C}", "\""), ("\u{201D}", "\""),
                       ("\u{2013}", "-"), ("\u{2014}", "-"), ("\u{00AD}", ""), ("\u{00A0}", " ")] {
            t = t.replacingOccurrences(of: a, with: b)
        }
        return squash(t)
    }

    /// A quote as it is looked for: normalised, without the marks round it.
    private static func bare(_ quote: String) -> String {
        normalize(quote).trimmingCharacters(in: CharacterSet(charactersIn: "\"'.,;: "))
    }

    /// How many words `s` has.
    static func words(_ s: String) -> Int { s.split(separator: " ").count }

    /// Ends on a question mark, and has no other.
    static func isOneQuestion(_ s: String) -> Bool { s.hasSuffix("?") && s.count { $0 == "?" } == 1 }

    /// Joins two asks: \u{201C}what passes, and what does it do?\u{201D} is two questions.
    static func joinsAsks(_ s: String) -> Bool {
        s.firstMatch(of: /(?i)\band (what|how|why|which|where|who|when|does|do|is|are)\b/) != nil
    }

    /// Whether `quote` really is in `passage`, word for word. Spaces don't count, as in `locate`: a PDF's text can run
    /// words together (\u{201C}theright\u{201D}) that the model, copying the sentence, rightly writes apart.
    static func quoted(_ quote: String, in passage: String) -> Bool {
        let q = bare(quote)
        return words(q) >= fewestWords && normalize(passage).contains(q) || locate(quote, in: passage) != nil
    }

    /// The model's filled-in form, accepted only when it decodes into the fixed form and its quote is in the passage.
    static func label(_ data: Data, passage: String) -> Verdict? {
        guard var l = try? JSONDecoder().decode(Verdict.self, from: data), quoted(l.quote, in: passage) else { return nil }
        // Only an answer short of the idea can hold a wrong one: \u{201C}idea\u{201D} means nothing contradicts the passage.
        if l.showed != .missing || (l.wrong ?? "").trimmingCharacters(in: .whitespaces).isEmpty { l.wrong = nil }
        return l
    }
}

/// Finding a model's quote in the book, and showing the book's own words round it.
nonisolated extension Grounding {
    /// Where `quote` is in `text`, word for word, in `text`'s UTF-16 units. Spaces and hyphens don't count, since a
    /// PDF's text has its own: it breaks ligatures apart (\u{201C}fi rst\u{201D}, \u{201C}specifi c\u{201D}), runs words on
    /// tight lines together, and keeps the hyphen of a word broken at a line's end, which a model copying the sentence
    /// writes as one word. Nor do a formula's marks, which a model writes its own way (`s_ij` for `s_{ij}`, `·` for `⋅`).
    static func locate(_ quote: String, in text: String) -> NSRange? {
        func letters(_ s: String) -> String {
            normalize(s.decomposedStringWithCompatibilityMapping).replacing("\u{22C5}", with: "\u{B7}")
                .filter { !$0.isWhitespace && !"-\u{2212}\u{00AD}^_{}".contains($0) }
        }
        let trimmed = bare(quote)
        let q = letters(trimmed)
        // A model copying a PDF's run-together line can send several words as one, so a long enough run counts too.
        guard words(trimmed) >= fewestWords || q.count >= 20 else { return nil }
        // The text's letters, remembering where each came from.
        var flat = ""
        var from: [Int] = []
        var at = 0
        for ch in text {
            for c in letters(String(ch)) { flat.append(c); from.append(at) }
            at += ch.utf16.count
        }
        guard !q.isEmpty, let r = flat.range(of: q) else { return nil }
        let a = flat.distance(from: flat.startIndex, to: r.lowerBound)
        let b = flat.distance(from: flat.startIndex, to: r.upperBound) - 1
        let end = from[b] + (text as NSString).rangeOfComposedCharacterSequence(at: from[b]).length
        return NSRange(location: from[a], length: end - from[a])
    }

    /// The paragraph holding `r`: what an answer to the card is read against. The sentence a card shows can name an
    /// idea whose reason the sentences before it give (\u{201C}This preservation\u{2026} I call Natural Selection\u{201D}), and
    /// read against that sentence alone, an answer without the reason looked whole. A paragraph longer than `most`
    /// (a PDF page can be one) gives way to the whole sentences within `most` characters around `r`.
    static func paragraph(around r: NSRange, in text: String, words: Set<String> = [], most: Int = 1500) -> String {
        let s = text as NSString
        guard s.length > most else { return mend(text, words: words) }
        var start = max(0, min(r.location - (most - r.length) / 2, s.length - most))
        var end = min(s.length, max(start + most, NSMaxRange(r)))
        while start > 0, start < r.location, !Self.ends(s, start - 1) { start += 1 }
        while end < s.length, end > NSMaxRange(r), !Self.ends(s, end - 1) { end -= 1 }
        return mend(s.substring(with: NSRange(location: start, length: end - start)), words: words)
    }

    /// The one sentence holding `r`: all of the book a card shows. A sentence too long to read at a glance gives
    /// way to the quote itself.
    static func sentence(around r: NSRange, in text: String, words: Set<String> = [], most: Int = 320) -> String {
        let s = text as NSString
        var start = r.location
        while start > 0, r.location - start < most, !Self.ends(s, start - 1) { start -= 1 }
        var end = r.location + r.length
        while end < s.length, end - start < most, !Self.ends(s, end) { end += 1 }
        // Cut short of its end, or by the limit going back, it isn't one sentence: the quote stands alone.
        guard end >= s.length || Self.ends(s, end), start == 0 || Self.ends(s, start - 1) else { return mend(s.substring(with: r), words: words) }
        // The previous sentence's closing bracket stays with it; this one's closing quote comes along.
        while start < r.location, Self.closer(s, start) { start += 1 }
        end = min(end + 1, s.length)
        while end < s.length, Self.closer(s, end) { end += 1 }
        return mend(s.substring(with: NSRange(location: start, length: end - start)), words: words)
    }

    private static func closer(_ s: NSString, _ i: Int) -> Bool {
        Unicode.Scalar(s.character(at: i)).map { ")]\"'\u{201D}\u{2019}".unicodeScalars.contains($0) } ?? false
    }

    /// Text for showing: one line, with a PDF's line-end hyphens mended. The book's own words decide each one: the
    /// halves join when the joined word is used elsewhere in it (\u{201C}traf- fic\u{201D} \u{2192} \u{201C}traffic\u{201D}),
    /// and keep their hyphen when both stand alone in it and the joined word doesn't (\u{201C}multiplicative-
    /// decrease\u{201D}). With nothing to go on, they join: most line-end hyphens only split a word.
    static func mend(_ s: String, words: Set<String> = []) -> String {
        squash(s).replacing(/(\p{L}+)- (\p{Ll}+)/) { m in
            let a = String(m.1), b = String(m.2), joined = (a + b).lowercased()
            let keep = !words.contains(joined) && words.contains(a.lowercased()) && words.contains(b.lowercased())
            return keep ? "\(a)-\(b)" : a + b
        }
    }

    /// The words a stretch of the book uses, lowercased, leaving out the halves of words broken across lines, so a
    /// half like \u{201C}fic\u{201D} never counts as a word of its own.
    static func vocabulary(_ text: String) -> Set<String> {
        let whole = text.replacing(/\p{L}+-\s+\p{L}+/, with: " ")
        return Set(whole.lowercased().split { !$0.isLetter }.map(String.init))
    }

    /// A sentence ends here: a full stop, question or exclamation mark followed by white space (or the end).
    private static func ends(_ s: NSString, _ i: Int) -> Bool {
        guard i >= 0, i < s.length, let u = Unicode.Scalar(s.character(at: i)), ".?!".unicodeScalars.contains(u) else { return false }
        // A closing bracket or quote can follow the mark: \u{201C}activity.)\u{201D} still ends the sentence.
        var j = i + 1
        while j < s.length, closer(s, j) { j += 1 }
        guard j < s.length else { return true }
        return Unicode.Scalar(s.character(at: j)).map(CharacterSet.whitespacesAndNewlines.contains) ?? false
    }
}
