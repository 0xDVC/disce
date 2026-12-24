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

/// Corners, four kinds and no others, so a card's buttons and rows follow its edge instead of each picking a curve:
/// buttons and one-line pills are capsules; anything inside a rounded thing takes its corner less the inset it sits
/// at, as macOS draws a window's controls.
enum Corner {
    /// What floats over the page or the shelf: the note and Ask card, the library's notices.
    static let panel = 22.0
    /// Things laid out side by side, and tips of two lines: a practice card, a theme tile, a day's tip.
    static let card = 12.0
    /// A row that lights under the pointer, a field.
    static let row = 8.0
}

extension ButtonStyle where Self == CoralLink {
    static var coralLink: CoralLink { CoralLink() }
}

/// Answers the press as it happens: the control gives a little under the pointer and comes back as it lifts. A wide
/// control gives less, so its ends don't travel further than a small one's.
struct Pressed: ButtonStyle {
    var scale: CGFloat = 0.9

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .foregroundStyle(.primary)
            .scaleEffect(configuration.isPressed ? scale : 1)
            .animation(.spring(duration: 0.2, bounce: 0), value: configuration.isPressed)
    }
}

nonisolated extension Color {
    init(hex: UInt32) {
        self.init(red: Double((hex >> 16) & 0xFF) / 255, green: Double((hex >> 8) & 0xFF) / 255, blue: Double(hex & 0xFF) / 255)
    }
}

nonisolated extension NSColor {
    convenience init(hex: UInt32, alpha: CGFloat = 1) {
        self.init(srgbRed: CGFloat(hex >> 16 & 0xFF) / 255, green: CGFloat(hex >> 8 & 0xFF) / 255, blue: CGFloat(hex & 0xFF) / 255, alpha: alpha)
    }
}

/// The rule beside a passage, or beside the field that answers it.
struct SideRule<Ink: ShapeStyle>: View {
    let ink: Ink
    init(_ ink: Ink) { self.ink = ink }

    var body: some View { RoundedRectangle(cornerRadius: 1.5).fill(ink).frame(width: 3) }
}

/// Words beside their rule, which runs exactly as long as they do.
struct Ruled<Ink: ShapeStyle, Content: View>: View {
    let ink: Ink
    let content: Content
    init(_ ink: Ink, @ViewBuilder content: () -> Content) { self.ink = ink; self.content = content() }

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            SideRule(ink)
            content
        }
        .fixedSize(horizontal: false, vertical: true)
    }
}

extension Animation {
    /// Quick to answer, then slow to settle: how anything arrives or grows without a spring.
    static func settling(_ seconds: TimeInterval) -> Animation { .timingCurve(0.23, 1, 0.32, 1, duration: seconds) }
}

extension View {
    /// A card over the page, heavily frosted, so the book's words never ghost through behind what it says.
    func cardSurface(_ paper: Color) -> some View {
        let shape = RoundedRectangle(cornerRadius: Corner.panel, style: .continuous)
        return background(paper.opacity(0.9), in: shape)
            .glassEffect(.regular, in: shape)
            .shadow(color: .black.opacity(0.12), radius: 20, y: 10)
    }
}

/// A row that darkens the moment it's pressed, as a Mac list row does.
struct PressRow: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background(RoundedRectangle(cornerRadius: Corner.row, style: .continuous).fill(.primary.opacity(configuration.isPressed ? 0.06 : 0)))
    }
}
