import AppKit

/// A menu item that runs a closure. The item keeps its runner, which is the item's target.
func MenuAction(_ title: String, symbol: String? = nil, on: Bool = false, _ run: @escaping @MainActor () -> Void) -> NSMenuItem {
    let runner = MenuRunner(run)
    let item = NSMenuItem(title: title, action: #selector(MenuRunner.fire), keyEquivalent: "")
    item.target = runner
    item.representedObject = runner
    if let symbol { item.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil) }
    item.state = on ? .on : .off
    return item
}

final class MenuRunner: NSObject {
    private let run: @MainActor () -> Void
    init(_ run: @escaping @MainActor () -> Void) { self.run = run }
    @objc func fire() { run() }
}

extension NSAppearance {
    var isDark: Bool { bestMatch(from: [.aqua, .darkAqua]) == .darkAqua }
}

extension NSImage {
    /// A meaning's ink as a small disc with a hairline edge, so the yellow holds its shape on a light menu; checked,
    /// it carries the checkmark itself, as the system's colour palettes do.
    static func dot(_ m: Meaning, size: CGFloat = 16, checked: Bool = false) -> NSImage {
        let image = NSImage(size: NSSize(width: size, height: size), flipped: false) { r in
            let disc = NSBezierPath(ovalIn: r.insetBy(dx: 0.5, dy: 0.5))
            m.nsColor.setFill()
            disc.fill()
            NSColor.black.withAlphaComponent(0.14).setStroke()
            disc.lineWidth = 0.5
            disc.stroke()
            if checked, let check = NSImage(systemSymbolName: "checkmark", accessibilityDescription: nil)?
                .withSymbolConfiguration(.init(pointSize: size * 0.5, weight: .bold)
                    .applying(.init(paletteColors: [NSColor.black.withAlphaComponent(0.62)]))) {
                let s = check.size
                check.draw(in: NSRect(x: r.midX - s.width / 2, y: r.midY - s.height / 2, width: s.width, height: s.height))
            }
            return true
        }
        image.accessibilityDescription = m.name
        return image
    }
}

/// The four meanings as a row of ink dots at the head of the right-click menu, as Books leads its menu with its
/// colours: a highlight's own meaning checked, and the one under the pointer named beside the row, since in Disce
/// each colour means something and the colour alone doesn't say what.
final class MeaningPalette: NSView {
    private let current: Meaning?
    private let pick: @MainActor (Meaning) -> Void
    private let name = NSTextField(labelWithString: "")

    static func item(current: Meaning?, _ pick: @escaping @MainActor (Meaning) -> Void) -> NSMenuItem {
        let item = NSMenuItem()
        item.view = MeaningPalette(current: current, pick: pick)
        return item
    }

    private init(current: Meaning?, pick: @escaping @MainActor (Meaning) -> Void) {
        self.current = current
        self.pick = pick
        super.init(frame: NSRect(x: 0, y: 0, width: 220, height: 30))
        autoresizingMask = [.width]
        // The first dot's centre sits over the items' text edge, below it.
        var x: CGFloat = 9
        for (i, m) in Meaning.allCases.enumerated() {
            let b = NSButton(image: .dot(m, checked: m == current), target: self, action: #selector(choose(_:)))
            b.isBordered = false
            b.imagePosition = .imageOnly
            b.tag = i
            b.frame = NSRect(x: x, y: 2, width: 26, height: 26)
            b.setAccessibilityLabel(m.name)
            addSubview(b)
            addTrackingArea(NSTrackingArea(rect: b.frame, options: [.mouseEnteredAndExited, .activeAlways], owner: self,
                                           userInfo: ["meaning": m.rawValue]))
            x += 26
        }
        name.font = .systemFont(ofSize: 12)
        name.textColor = .secondaryLabelColor
        name.frame = NSRect(x: x + 6, y: 7, width: 90, height: 16)
        name.stringValue = current?.name ?? ""
        addSubview(name)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func mouseEntered(with event: NSEvent) {
        guard let raw = event.trackingArea?.userInfo?["meaning"] as? String, let m = Meaning(rawValue: raw) else { return }
        name.stringValue = m.name
    }

    override func mouseExited(with event: NSEvent) { name.stringValue = current?.name ?? "" }

    @objc private func choose(_ sender: NSButton) {
        let m = Meaning.allCases[sender.tag], pick = pick
        enclosingMenuItem?.menu?.cancelTracking()
        Task { @MainActor in pick(m) }
    }
}
