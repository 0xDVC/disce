import SwiftUI

/// The icon's colours, as the app uses them: coral for what to do next, set on ink and paper. Each is read from the
/// asset catalog by name, with its own Dark Mode value, so it stays the icon's coral whatever accent the Mac is set
/// to (`Color.accentColor` gives way to the one chosen in System Settings).
extension Color {
    /// The icon's coral, for marks: a checkmark, a chosen ring, a note's marker, the drop target.
    static let coral = Color("AccentColor")
    /// A step deeper, under a white label: the one button to press next.
    static let coralFill = Color("CoralFill")
    /// Coral as words: deep enough on paper to read at link size, lighter on a dark page.
    static let coralText = Color("CoralText")
}

/// A text button in coral, where the system's link style is always blue.
struct CoralLink: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .foregroundStyle(Color.coralText)
            .opacity(configuration.isPressed ? 0.55 : 1)
            .pointerStyle(.link)
    }
}

extension ButtonStyle where Self == CoralLink {
    static var coralLink: CoralLink { CoralLink() }
}
