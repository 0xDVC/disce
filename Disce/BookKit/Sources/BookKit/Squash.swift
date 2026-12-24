/// One line of `s`: every run of white space, line breaks included, becomes one space, and none is left at its ends.
public func squash(_ s: String) -> String { s.split(whereSeparator: \.isWhitespace).joined(separator: " ") }
