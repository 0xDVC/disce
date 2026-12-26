import AppKit
import SwiftUI

/// Whether a key pressed over the page starts a question in the margin ask's field: a letter, digit or sign typed
/// on its own or with ⇧ or ⌥. A shortcut (⌘, ⌃), Space, Esc and the other control keys, and the arrow and function
/// keys, keep their jobs on the page.
nonisolated func startsQuestion(_ characters: String?, _ flags: NSEvent.ModifierFlags) -> Bool {
    guard flags.isDisjoint(with: [.command, .control]), let characters, let first = characters.unicodeScalars.first,
          characters != " " else { return false }
    if first.properties.generalCategory == .control { return false }
    return !(0xF700...0xF8FF).contains(first.value)
}

/// The margin ask's text field: 16 pt words that grow to `maxLines` and then scroll, with a coral caret that glows and
/// beats, and `ghost` after the words while it fits on their line. Return sends, ⇧Return starts a new line, Esc
/// cancels. A new `focus` value puts the caret in it, at the end.
struct AskField: NSViewRepresentable {
    @Binding var text: String
    let prompt: String
    var ghost: String? = nil
    var maxLines = 4
    let focus: Int
    let onSend: () -> Void
    let onCancel: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = AskScroll()
        scroll.drawsBackground = false
        // No scroll bar: with scroll bars always shown (a Mac with a mouse) it would sit as a grey slab by the colours.
        // Past four lines the words still scroll, with the wheel and with the caret.
        scroll.hasVerticalScroller = false
        scroll.borderType = .noBorder
        // TextKit 1, whose layout manager says where each character sits, for the caret drawn by hand.
        let storage = NSTextStorage(), layout = NSLayoutManager(), container = NSTextContainer()
        storage.addLayoutManager(layout)
        layout.addTextContainer(container)
        let view = AskTextView(frame: .zero, textContainer: container)
        view.delegate = context.coordinator
        view.isRichText = false
        view.importsGraphics = false
        view.allowsUndo = true
        view.drawsBackground = false
        view.isVerticallyResizable = true
        view.isHorizontallyResizable = false
        view.minSize = .zero
        view.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: .greatestFiniteMagnitude)
        view.autoresizingMask = [.width]
        view.textContainer?.widthTracksTextView = true
        view.textContainer?.lineFragmentPadding = 0
        view.textContainerInset = NSSize(width: AskTextView.lead, height: 0)
        view.font = AskTextView.font
        view.textColor = .labelColor
        view.typingAttributes = AskTextView.attributes
        view.insertionPointColor = .clear
        view.isAutomaticQuoteSubstitutionEnabled = false
        view.string = text
        scroll.documentView = view
        context.coordinator.seen = focus
        update(view)
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        context.coordinator.field = self
        guard let view = scroll.documentView as? AskTextView else { return }
        if view.string != text { view.string = text }
        update(view)
        if context.coordinator.seen != focus {
            context.coordinator.seen = focus
            DispatchQueue.main.async {
                view.window?.makeFirstResponder(view)
                view.moveToEndOfDocument(nil)
            }
        }
    }

    private func update(_ view: AskTextView) {
        view.prompt = prompt
        view.ghost = ghost
        view.setAccessibilityPlaceholderValue(prompt)
        view.needsDisplay = true
        view.placeCaret()
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView scroll: NSScrollView, context: Context) -> CGSize? {
        guard let view = scroll.documentView as? AskTextView, let lm = view.layoutManager, let tc = view.textContainer else { return nil }
        let width = proposal.width ?? 240
        tc.size = NSSize(width: max(1, width - AskTextView.lead * 2), height: .greatestFiniteMagnitude)
        lm.ensureLayout(for: tc)
        let line = lm.defaultLineHeight(for: AskTextView.font)
        let used = max(line, lm.usedRect(for: tc).height)
        return CGSize(width: width, height: ceil(min(used, line * CGFloat(maxLines))))
    }

    final class Coordinator: NSObject, NSTextViewDelegate {
        var field: AskField
        var seen = 0
        init(_ field: AskField) { self.field = field }

        func textDidChange(_ n: Notification) {
            guard let view = n.object as? AskTextView else { return }
            field.text = view.string
            view.keyed()
        }

        func textViewDidChangeSelection(_ n: Notification) { (n.object as? AskTextView)?.placeCaret() }

        func textView(_ view: NSTextView, doCommandBy selector: Selector) -> Bool {
            switch selector {
            case #selector(NSResponder.insertNewline(_:)):
                if NSApp.currentEvent?.modifierFlags.contains(.shift) == true { view.insertNewlineIgnoringFieldEditor(nil); return true }
                field.onSend()
                return true
            case #selector(NSResponder.insertLineBreak(_:)):
                view.insertNewlineIgnoringFieldEditor(nil)
                return true
            case #selector(NSResponder.cancelOperation(_:)):
                field.onCancel()
                return true
            default:
                return false
            }
        }
    }
}

/// Keeps its text view as wide as itself; SwiftUI sizes the scroll view after the text view is made.
private final class AskScroll: NSScrollView {
    override func layout() {
        super.layout()
        guard let view = documentView as? NSTextView, view.frame.width != contentSize.width else { return }
        view.setFrameSize(NSSize(width: contentSize.width, height: max(view.frame.height, contentSize.height)))
        view.sizeToFit()
        fade()
    }

    override func reflectScrolledClipView(_ clip: NSClipView) {
        super.reflectScrolledClipView(clip)
        fade()
    }

    /// Past four lines, the words fade where more of them are scrolled out of sight, above or below, instead of
    /// stopping at a hard edge. The caret sits on the scroll view's own layer, outside the fade.
    private func fade() {
        guard let doc = documentView else { return }
        let clip = contentView, b = clip.bounds
        let above = b.minY > 0.5, below = b.maxY < doc.frame.height - 0.5
        guard above || below else { clip.layer?.mask = nil; return }
        clip.wantsLayer = true
        let mask = (clip.layer?.mask as? CAGradientLayer) ?? CAGradientLayer()
        let edge = min(0.3, 12 / max(1, b.height))
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        mask.frame = clip.layer?.bounds ?? b
        // The clip view is flipped, so the gradient's start is the field's top.
        mask.colors = [NSColor.black.withAlphaComponent(above ? 0 : 1).cgColor, NSColor.black.cgColor,
                       NSColor.black.cgColor, NSColor.black.withAlphaComponent(below ? 0 : 1).cgColor]
        mask.locations = [0, NSNumber(value: Double(edge)), NSNumber(value: Double(1 - edge)), 1]
        mask.startPoint = CGPoint(x: 0.5, y: clip.isFlipped ? 0 : 1)
        mask.endPoint = CGPoint(x: 0.5, y: clip.isFlipped ? 1 : 0)
        clip.layer?.mask = mask
        CATransaction.commit()
    }
}

/// The field's text view: it draws its own caret, its prompt while empty, and the ghost after the words.
final class AskTextView: NSTextView {
    static let font = NSFont.systemFont(ofSize: 16)
    static let attributes: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: NSColor.labelColor, .kern: -0.1]
    /// From the field's edge to its words, where the caret stands at rest.
    static let lead: CGFloat = 6

    var prompt = ""
    var ghost: String?
    private let caret = CaretLayer()
    private var still: DispatchWorkItem?
    /// Just typed in: the caret holds still.
    private var holding = false

    override init(frame: NSRect, textContainer: NSTextContainer?) {
        super.init(frame: frame, textContainer: textContainer)
        caret.bar.zPosition = 10
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    override func becomeFirstResponder() -> Bool { defer { placeCaret() }; return super.becomeFirstResponder() }
    override func resignFirstResponder() -> Bool { defer { placeCaret() }; return super.resignFirstResponder() }
    private var observers: [NSObjectProtocol] = []

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        observers.forEach(NotificationCenter.default.removeObserver)
        observers = []
        let center = NotificationCenter.default
        let place: @Sendable (Notification) -> Void = { [weak self] _ in MainActor.assumeIsolated { self?.placeCaret() } }
        if let window {
            // Another app in front puts the caret to rest; coming back lights it again.
            observers += [NSWindow.didBecomeKeyNotification, NSWindow.didResignKeyNotification].map {
                center.addObserver(forName: $0, object: window, queue: .main, using: place)
            }
        }
        // The caret lies in the scroll view's layer, over the clip view, so its glow isn't cut at the words' edge.
        if let scroll = enclosingScrollView {
            scroll.wantsLayer = true
            scroll.layer?.masksToBounds = false
            if caret.bar.superlayer !== scroll.layer { scroll.layer?.addSublayer(caret.bar) }
            scroll.contentView.postsBoundsChangedNotifications = true
            observers.append(center.addObserver(forName: NSView.boundsDidChangeNotification, object: scroll.contentView, queue: .main, using: place))
        }
        placeCaret()
    }
    override func layout() {
        super.layout()
        placeCaret()
    }
    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        caret.paint(in: self)
    }

    /// The caret holds still for half a second after a key, then beats again.
    func keyed() {
        still?.cancel()
        holding = true
        caret.beat(false)
        let w = DispatchWorkItem { [weak self] in self?.holding = false; self?.placeCaret() }
        still = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5, execute: w)
        placeCaret()
        needsDisplay = true
    }

    /// Where the words would go next: in focus, at the insertion point; out of focus, only while the field is empty,
    /// since typing over the page will land there.
    func placeCaret() {
        guard let scroll = enclosingScrollView else { return }
        let focused = window?.firstResponder === self && window?.isKeyWindow == true
        // Out of focus, an empty field keeps a quiet caret where typing over the page will land; not while another
        // field has the keys, which would leave two carets on screen.
        let waiting = !focused && string.isEmpty && !(window?.firstResponder is NSText)
        let line = lineRect(at: focused ? selectedRange().location : 0)
        // Scrolled out of the field, a line's caret waits until it comes back.
        let shown = (focused || waiting) && visibleRect.insetBy(dx: -2, dy: -1).contains(CGPoint(x: line.minX, y: line.midY))
        caret.paint(in: self)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        caret.bar.isHidden = !shown
        // Centred on the gap between two letters, as the system's caret is, so it never touches the one before.
        if shown { caret.bar.frame = scroll.convert(CGRect(x: line.minX - 1, y: line.midY - 10, width: 2, height: 20), from: self) }
        CATransaction.commit()
        caret.lit(focused && shown)
        if focused, shown, !holding { caret.beat(true) } else if !focused { caret.beat(false) }
    }

    /// The caret's spot for a character index: x where it goes, on its line.
    private func lineRect(at i: Int) -> CGRect {
        let o = textContainerOrigin
        guard let lm = layoutManager, let tc = textContainer else { return CGRect(x: o.x, y: o.y, width: 0, height: 19) }
        let line = lm.defaultLineHeight(for: Self.font)
        let s = string as NSString
        lm.ensureLayout(for: tc)
        if s.length == 0 { return CGRect(x: o.x, y: o.y, width: 0, height: line) }
        if i >= s.length, s.character(at: s.length - 1) == 10 {
            let r = lm.extraLineFragmentRect
            return CGRect(x: o.x + r.minX, y: o.y + r.minY, width: 0, height: r.height)
        }
        let atEnd = i >= s.length
        let g = lm.glyphIndexForCharacter(at: atEnd ? s.length - 1 : i)
        let frag = lm.lineFragmentRect(forGlyphAt: g, effectiveRange: nil)
        let x = atEnd ? lm.boundingRect(forGlyphRange: NSRange(location: g, length: 1), in: tc).maxX : frag.minX + lm.location(forGlyphAt: g).x
        return CGRect(x: o.x + x, y: o.y + frag.minY, width: 0, height: frag.height)
    }

    override func draw(_ dirty: NSRect) {
        super.draw(dirty)
        let soft = NSColor.secondaryLabelColor
        if string.isEmpty {
            let r = lineRect(at: 0)
            let a: [NSAttributedString.Key: Any] = [.font: Self.font, .foregroundColor: soft, .kern: -0.1]
            let size = (prompt as NSString).size(withAttributes: a)
            (prompt as NSString).draw(at: CGPoint(x: r.minX + 4, y: r.midY - size.height / 2), withAttributes: a)
        } else if let ghost, !ghost.isEmpty {
            let end = lineRect(at: (string as NSString).length)
            let a: [NSAttributedString.Key: Any] = [.font: Self.font, .foregroundColor: soft.withAlphaComponent(0.75), .kern: -0.1]
            let size = (ghost as NSString).size(withAttributes: a)
            if end.minX + 7 + size.width <= bounds.width - Self.lead {
                (ghost as NSString).draw(at: CGPoint(x: end.minX + 7, y: end.midY - size.height / 2), withAttributes: a)
            }
        }
    }
}

/// The coral caret: a 2×20 bar, fully round, that glows while the field has the keys, as if lit from inside. It
/// breathes every 1.15 s: the glow eases down to a third and back, the bar only softens, so it reads as one light
/// rather than a flicker. Waiting out of focus, it stands still and dim, without its glow, so it never pulls the eye off
/// the page.
private final class CaretLayer {
    let bar = CALayer()
    /// The glow: a tight warm core and a soft coral bloom. Kept close to the bar, so letters beside it stay clean.
    private let glow = CALayer()
    private let warm = CALayer()
    private let wide = CALayer()
    private var beating = false

    init() {
        bar.cornerRadius = 1
        glow.frame = CGRect(x: 0, y: 0, width: 2, height: 20)
        glow.opacity = 0
        for (layer, spread, blur) in [(wide, CGFloat(1.5), CGFloat(7)), (warm, 0.5, 2.5)] {
            layer.shadowOffset = .zero
            layer.shadowRadius = blur
            layer.shadowOpacity = 1
            layer.frame = glow.bounds
            layer.shadowPath = CGPath(roundedRect: CGRect(x: -spread, y: -spread, width: 2 + spread * 2, height: 20 + spread * 2),
                                      cornerWidth: 1 + spread, cornerHeight: 1 + spread, transform: nil)
            glow.addSublayer(layer)
        }
        bar.addSublayer(glow)
    }

    func paint(in view: NSView) {
        let dark = view.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
        view.effectiveAppearance.performAsCurrentDrawingAppearance {
            let coral = NSColor(named: "AccentColor") ?? .systemOrange
            bar.backgroundColor = coral.cgColor
            // On a dark page the glow adds light, as light does; on a light page that would vanish into the white,
            // so there it is a faint tint of the bar's own colour instead.
            warm.shadowColor = NSColor(red: 1, green: 0xB4 / 255, blue: 0x6B / 255, alpha: dark ? 0.7 : 0.45).cgColor
            wide.shadowColor = coral.withAlphaComponent(dark ? 0.35 : 0.2).cgColor
            glow.compositingFilter = dark ? "plusL" : nil
        }
    }

    /// Lit while the field has the keys: the glow fades in quickly, and out the same way.
    func lit(_ on: Bool) {
        let target: Float = on ? 1 : 0
        guard glow.opacity != target else { bar.opacity = on ? 1 : 0.4; return }
        CATransaction.begin()
        CATransaction.setAnimationDuration(0.15)
        CATransaction.setAnimationTimingFunction(.init(name: .easeOut))
        glow.opacity = target
        bar.opacity = on ? 1 : 0.4
        CATransaction.commit()
    }

    func beat(_ on: Bool) {
        let go = on && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        guard go != beating else { return }
        beating = go
        bar.removeAnimation(forKey: "beat")
        glow.removeAnimation(forKey: "beat")
        guard go else { return }
        // The bar only softens; its glow does most of the breathing. Dimmed hard, coral on a dark page turns brown.
        for (layer, low) in [(bar, 0.55), (glow, 0.3)] {
            let a = CABasicAnimation(keyPath: "opacity")
            a.fromValue = 1
            a.toValue = low
            a.duration = 1.15 / 2
            a.autoreverses = true
            a.repeatCount = .infinity
            a.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            // It starts from full, at once, so a key or a click never meets it at its dimmest.
            a.beginTime = layer.convertTime(CACurrentMediaTime(), from: nil) + 0.35
            a.fillMode = .backwards
            layer.add(a, forKey: "beat")
        }
    }
}

#Preview("Ask field") {
    VStack(alignment: .leading, spacing: 18) {
        ForEach([ColorScheme.light, .dark], id: \.self) { scheme in
            VStack(alignment: .leading, spacing: 14) {
                AskFieldSample(text: "")
                AskFieldSample(text: "Why divide by the root")
                AskFieldSample(text: "Why divide by the root of d? Wouldn't the scores just get bigger as the key gets longer, and the softmax pick one token?")
            }
            .padding(16).frame(width: 360).background(Color(nsColor: .textBackgroundColor)).environment(\.colorScheme, scheme)
        }
    }
    .padding()
}

private struct AskFieldSample: View {
    @State var text: String
    var body: some View {
        AskField(text: $text, prompt: "Ask about this", ghost: "— Ask the Book", focus: 0, onSend: {}, onCancel: {})
            .padding(.vertical, 12)
            .background(.primary.opacity(0.055), in: .rect(cornerRadius: 18))
    }
}

