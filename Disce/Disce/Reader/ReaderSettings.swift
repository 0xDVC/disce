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
