import SwiftUI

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
