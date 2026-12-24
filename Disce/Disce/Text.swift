import Foundation

/// One line of `s`: every run of white space, line breaks included, becomes one space, and none is left at its ends.
nonisolated func squash(_ s: String) -> String { s.split(whereSeparator: \.isWhitespace).joined(separator: " ") }

nonisolated extension String {
    /// Nil when there's nothing in it.
    var nonEmpty: String? { isEmpty ? nil : self }
}
