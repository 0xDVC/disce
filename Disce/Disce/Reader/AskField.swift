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
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.scrollerStyle = .overlay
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
    private var scrolled: NSObjectProtocol?

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if let o = scrolled { NotificationCenter.default.removeObserver(o); scrolled = nil }
        // The caret lies in the scroll view's layer, over the clip view, so its glow isn't cut at the words' edge.
        if let scroll = enclosingScrollView {
            scroll.wantsLayer = true
            scroll.layer?.masksToBounds = false
            if caret.bar.superlayer !== scroll.layer { scroll.layer?.addSublayer(caret.bar) }
            scroll.contentView.postsBoundsChangedNotifications = true
            scrolled = NotificationCenter.default.addObserver(forName: NSView.boundsDidChangeNotification, object: scroll.contentView, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.placeCaret() }
            }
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
        let w = DispatchWorkItem { [weak self] in self?.holding = false; self?.caret.beat(true) }
        still = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5, execute: w)
        placeCaret()
        needsDisplay = true
    }

    /// Where the words would go next: in focus, at the insertion point; out of focus, only while the field is empty,
    /// since typing over the page will land there.
    func placeCaret() {
        guard let scroll = enclosingScrollView else { return }
        let focused = window?.firstResponder === self
        let line = lineRect(at: focused ? selectedRange().location : 0)
        // Scrolled out of the field, a line's caret waits until it comes back.
        let shown = (focused || string.isEmpty) && visibleRect.insetBy(dx: -2, dy: -1).contains(CGPoint(x: line.minX, y: line.midY))
        caret.paint(in: self)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        caret.bar.isHidden = !shown
        if shown { caret.bar.frame = scroll.convert(CGRect(x: line.minX, y: line.midY - 10, width: 2, height: 20), from: self) }
        CATransaction.commit()
        if shown, !holding, caret.bar.animation(forKey: CaretLayer.beatKey) == nil { caret.beat(true) }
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
            (prompt as NSString).draw(at: CGPoint(x: r.minX + 3, y: r.midY - size.height / 2), withAttributes: a)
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

/// The glowing coral caret: a 2×20 bar, corner 2, with a warm inner glow and a wide coral one. It beats every 1.15 s,
/// from full down to 18% and back.
private final class CaretLayer {
    static let beatKey = "beat"
    let bar = CALayer()
    private let warm = CALayer()
    private let wide = CALayer()

    init() {
        bar.cornerRadius = 1
        for (glow, spread, blur) in [(wide, CGFloat(4), CGFloat(13)), (warm, 1, 5)] {
            glow.shadowOffset = .zero
            glow.shadowRadius = blur
            glow.shadowOpacity = 1
            glow.frame = CGRect(x: 0, y: 0, width: 2, height: 20)
            glow.shadowPath = CGPath(roundedRect: CGRect(x: -spread, y: -spread, width: 2 + spread * 2, height: 20 + spread * 2),
                                     cornerWidth: 1 + spread, cornerHeight: 1 + spread, transform: nil)
            bar.addSublayer(glow)
        }
    }

    func paint(in view: NSView) {
        view.effectiveAppearance.performAsCurrentDrawingAppearance {
            let coral = NSColor(named: "AccentColor") ?? .systemOrange
            bar.backgroundColor = coral.cgColor
            warm.shadowColor = NSColor(red: 1, green: 0xB4 / 255, blue: 0x6B / 255, alpha: 0.75).cgColor
            wide.shadowColor = coral.withAlphaComponent(0.42).cgColor
        }
    }

    func beat(_ on: Bool) {
        bar.removeAnimation(forKey: Self.beatKey)
        guard on, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { return }
        let a = CAKeyframeAnimation(keyPath: "opacity")
        a.values = [1, 1, 0.18, 1]
        a.keyTimes = [0, 0.45, 0.72, 1]
        a.timingFunctions = [.init(name: .linear), .init(name: .easeInEaseOut), .init(name: .easeInEaseOut)]
        a.duration = 1.15
        a.repeatCount = .infinity
        bar.add(a, forKey: Self.beatKey)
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

