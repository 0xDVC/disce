import CoreImage
import SwiftUI

/// Page & Type: shared by every book, remembered between launches.
nonisolated struct ReaderSettings: Codable, Equatable {
    enum Layout: String, Codable, CaseIterable {
        case scroll, one, two
        var label: String { switch self { case .scroll: "Scroll"; case .one: "Single Page"; case .two: "Two Pages" } }
        /// The name inside the Aa capsule, where space is tight.
        var short: String { switch self { case .scroll: "Scroll"; case .one: "Single"; case .two: "Two Pages" } }
    }

    enum Theme: String, Codable, CaseIterable {
        case paper, sepia, night

        /// Paper and Sepia follow the Mac into Dark Mode, as Books' themes do, each with a dark page of its own.
        /// Night is dark either way. A note's marker in the page is the icon's coral, as in the note it opens: the
        /// CoralText colour, deeper still on Sepia's cream so it reads.
        func colors(dark: Bool) -> (bg: UInt32, fg: UInt32, link: UInt32) {
            switch (self, dark) {
            case (.paper, false): (0xFFFFFF, 0x111111, 0xC64F3C)
            case (.paper, true): (0x1E1E1E, 0xE2E2E2, 0xF28E78)
            case (.sepia, false): (0xF8F1E3, 0x3B2F20, 0xB4442F)
            case (.sepia, true): (0x29241D, 0xDDCFB6, 0xF28E78)
            case (.night, _): (0x121212, 0xCFCFCF, 0xF28E78)
            }
        }
        /// A PDF can't be restyled, so its pages are tinted instead: white paper becomes this theme's page and black
        /// type its ink, and the dark pages turn their colours back round so pictures and highlights keep their hues.
        /// Paper in daylight is the page as printed.
        func pdfFilters(dark: Bool) -> [CIFilter] {
            guard self != .paper || dark else { return [] }
            let c = colors(dark: dark)
            // Core Image works in linear light; the theme's colours are sRGB.
            func linear(_ hex: UInt32, _ shift: UInt32) -> CGFloat {
                let v = CGFloat((hex >> shift) & 0xFF) / 255
                return v <= 0.04045 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4)
            }
            let (bg, fg) = ([16, 8, 0].map { linear(c.bg, $0) }, [16, 8, 0].map { linear(c.fg, $0) })
            let m = CIFilter(name: "CIColorMatrix")!
            m.setValue(CIVector(x: bg[0] - fg[0], y: 0, z: 0, w: 0), forKey: "inputRVector")
            m.setValue(CIVector(x: 0, y: bg[1] - fg[1], z: 0, w: 0), forKey: "inputGVector")
            m.setValue(CIVector(x: 0, y: 0, z: bg[2] - fg[2], w: 0), forKey: "inputBVector")
            m.setValue(CIVector(x: 0, y: 0, z: 0, w: 1), forKey: "inputAVector")
            m.setValue(CIVector(x: fg[0], y: fg[1], z: fg[2], w: 0), forKey: "inputBiasVector")
            guard dark, let hue = CIFilter(name: "CIHueAdjust") else { return [m] }
            // Turned half round first, so the inversion turns them back; white and black stay as they are.
            hue.setValue(CGFloat.pi, forKey: kCIInputAngleKey)
            return [hue, m]
        }

        func background(dark: Bool) -> Color { Color(hex: colors(dark: dark).bg) }
        func ink(dark: Bool) -> Color { Color(hex: colors(dark: dark).fg) }
        func css(dark: Bool) -> (bg: String, fg: String, link: String) {
            let c = colors(dark: dark), hex = { String(format: "#%06x", $0) }
            return (hex(c.bg), hex(c.fg), hex(c.link))
        }
    }

    var layout: Layout = .two
    var theme: Theme = .paper
    var size: Double = 17
    var serif = true
    var lineHeight = 1.45

    static let sizes: [Double] = [13, 14, 15, 16, 17, 19, 21, 24, 28, 32]

    /// One size bigger (`d` 1) or smaller (-1), stopping at the ends.
    mutating func step(_ d: Int) {
        let sizes = Self.sizes
        let i = sizes.firstIndex { $0 >= size } ?? sizes.count - 1
        size = sizes[max(0, min(sizes.count - 1, i + d))]
    }

    static var saved: ReaderSettings {
        get {
            UserDefaults.standard.data(forKey: "reader").flatMap { try? JSONDecoder().decode(ReaderSettings.self, from: $0) } ?? ReaderSettings()
        }
        set { UserDefaults.standard.set(try? JSONEncoder().encode(newValue), forKey: "reader") }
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

/// The Aa popover, after Books: size, theme, font, layout, in the order people reach for them.
/// No labels or dividers; each group shows its own choice (a ring, a check, a filled segment).
/// Every change applies at once and keeps the reader's place.
struct TypePopover: View {
    @Binding var settings: ReaderSettings
    /// The Mac is in Dark Mode, so the swatches show Paper and Sepia's dark pages, as the page would.
    let systemDark: Bool
    /// The open book when it's a PDF: its type is printed, so size zooms its pages and the fonts are off.
    var pdf: ReaderModel? = nil

    var body: some View {
        VStack(spacing: 16) {
            size
            themes
            VStack(spacing: 2) {
                fontRow("New York", serif: true)
                fontRow("San Francisco", serif: false)
            }
            .disabled(pdf != nil)
            .opacity(pdf != nil ? 0.4 : 1)
            .help(pdf != nil ? "A PDF keeps the fonts it was printed in" : "")
            layout
        }
        .padding(14)
        .focusEffectDisabled()
        .frame(width: 248)
    }

    /// Smaller · larger, as one capsule; the tap target is the whole half.
    private var size: some View {
        HStack(spacing: 0) {
            stepper(-1, size: 13, disabled: pdf.map { $0.pdfZoom <= 1.01 } ?? (settings.size <= ReaderSettings.sizes.first!))
            Rectangle().fill(.separator).frame(width: 1, height: 18)
            stepper(1, size: 19, disabled: pdf.map { $0.pdfZoom >= ReaderModel.pdfZooms.last! - 0.01 } ?? (settings.size >= ReaderSettings.sizes.last!))
        }
        .frame(height: 36)
        .background(.fill.tertiary, in: Capsule())
    }

    private func stepper(_ d: Int, size: CGFloat, disabled: Bool) -> some View {
        Button { if let pdf { pdf.zoomPDF(d) } else { settings.step(d) } } label: {
            Text("A").font(.system(size: size, weight: .regular, design: settings.serif ? .serif : .default))
                .frame(maxWidth: .infinity, maxHeight: .infinity).contentShape(Rectangle())
        }
        .buttonStyle(.plain).disabled(disabled)
        .help(pdf != nil ? (d < 0 ? "Zoom Out (\u{2318}\u{2212})" : "Zoom In (\u{2318}+)") : (d < 0 ? "Smaller (\u{2318}\u{2212})" : "Bigger (\u{2318}+)"))
    }

    /// Layout as one capsule matching the size control, named in words: symbols for these three didn't read.
    /// The chosen segment is a raised pill, not an accent fill. The View menu has the same choice (⌘1–⌘3).
    private var layout: some View {
        HStack(spacing: 2) {
            ForEach([ReaderSettings.Layout.one, .two, .scroll], id: \.self) { l in
                Button { settings.layout = l } label: {
                    Text(l.short).font(.system(size: 12, weight: settings.layout == l ? .semibold : .regular))
                        .lineLimit(1).minimumScaleFactor(0.85)
                        .foregroundStyle(settings.layout == l ? .primary : .secondary)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .background {
                            if settings.layout == l {
                                Capsule().fill(.background).shadow(color: .black.opacity(0.12), radius: 2, y: 1)
                            }
                        }
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .help(l.label)
                .accessibilityLabel(l.label)
                .accessibilityAddTraits(settings.layout == l ? .isSelected : [])
            }
        }
        .padding(3)
        .frame(height: 36)
        .background(.fill.tertiary, in: Capsule())
        .animation(.smooth(duration: 0.2), value: settings.layout)
    }

    /// Each theme is a tile of the page itself, as in Books: "Aa" in its ink and the font in use, and its name under
    /// it. The chosen one is edged in coral.
    private var themes: some View {
        HStack(spacing: 8) {
            ForEach(ReaderSettings.Theme.allCases, id: \.self) { theme in
                let tile = RoundedRectangle(cornerRadius: Corner.card, style: .continuous)
                let design: Font.Design = settings.serif ? .serif : .default
                Button { settings.theme = theme } label: {
                    VStack(spacing: 1) {
                        Text("Aa").font(.system(size: 24, design: design))
                        Text(theme.rawValue.capitalized).font(.system(size: 11.5, design: design))
                    }
                    .foregroundStyle(theme.ink(dark: systemDark))
                    .frame(maxWidth: .infinity).frame(height: 62)
                    .background(theme.background(dark: systemDark), in: tile)
                    .overlay(tile.strokeBorder(.primary.opacity(0.12), lineWidth: 0.5))
                    .overlay(tile.strokeBorder(Color.coral, lineWidth: 2).opacity(settings.theme == theme ? 1 : 0))
                    .contentShape(tile)
                }
                .buttonStyle(Pressed(scale: 0.96))
                .accessibilityLabel(theme.rawValue.capitalized)
                .accessibilityAddTraits(settings.theme == theme ? .isSelected : [])
            }
        }
        .animation(.smooth(duration: 0.2), value: settings.theme)
    }

    /// Fonts are named in their own face, so the choice shows what it does; a check marks the one in use.
    private func fontRow(_ name: String, serif: Bool) -> some View {
        FontRow(name: name, serif: serif, chosen: settings.serif == serif) { settings.serif = serif }
    }

}

private struct FontRow: View {
    let name: String
    let serif: Bool
    let chosen: Bool
    let action: () -> Void
    @State private var hover = false

    var body: some View {
        Button(action: action) {
            HStack {
                Text(name).font(.system(size: 14, design: serif ? .serif : .default))
                Spacer()
                Image(systemName: "checkmark").font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Color.coral).opacity(chosen ? 1 : 0)
            }
            .padding(.horizontal, 10)
            .frame(height: 32)
            .background(RoundedRectangle(cornerRadius: Corner.row, style: .continuous).fill(.primary.opacity(hover ? 0.06 : 0)))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
        .accessibilityAddTraits(chosen ? .isSelected : [])
    }
}
