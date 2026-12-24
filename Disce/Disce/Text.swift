import Foundation

nonisolated extension String {
    /// Nil when there's nothing in it.
    var nonEmpty: String? { isEmpty ? nil : self }
}
