import AppKit
import PDFKit

/// The page keys, wherever focus is in the reader window (the page, the Contents list, a toolbar button): ← and →
/// turn a page in every layout; Space, ↑ ↓ and Page Up/Down turn one in the paged layouts and scroll in Scroll; Esc
/// puts away the margin ask, an open figure or the Show Me pane; letters typed over words selected start a question.
/// Typing in a field, a held modifier, the practice space and the Show Me
/// pane keep their keys.
func pageKeys(_ model: ReaderModel, in view: NSView) -> Any? {
    let ahead = TypedAhead()
    return NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak view, weak model] e in
        guard let view, let model, let w = view.window, e.window === w, !model.covered else { return e }
        // Keys typed while the margin ask's field is still taking the caret follow the one that opened it, in order.
        if ahead.waiting { ahead.keys.append(e); return nil }
        guard !(w.firstResponder is NSText) else { return e }
        let key = Key(rawValue: e.keyCode)
        let held = e.modifierFlags.intersection([.command, .option, .control, .shift])
        // ⇧ and an arrow change the words selected on a PDF page, with their capsule showing or closed by a scroll; the
        // page script does it for a book.
        if held == .shift, let key, [.left, .right, .down, .up].contains(key), model.pdf != nil {
            return model.pdfExtend(e.keyCode) ? nil : e
        }
        // Typing over words selected or a passage asked about goes to the margin ask's field: the key that opened it is
        // its first letter, typed into it once it has the caret.
        if case .field = model.askStage, startsQuestion(e.characters, e.modifierFlags) || pastesText(e, held) {
            model.focusAsk()
            ahead.start(e, in: w)
            return nil
        }
        guard held.isEmpty else { return e }
        // A popover (Aa, a footnote) never takes the keys from the window, so Esc comes here first: it closes the
        // popover, the thing in front, and not the Show Me pane behind it.
        if key == .escape, w.childWindows?.contains(where: { $0.isVisible && $0.className.hasSuffix("PopoverWindow") }) == true {
            return e
        }
        // Esc puts away the margin ask, an open note, an open figure, then the Show Me pane.
        if key == .escape, model.askStage != .hidden { model.putAwayAsk(); return nil }
        if key == .escape, model.openMark != nil { model.openMark = nil; return nil }
        if key == .escape, model.figure != nil { model.closeFigure(); return nil }
        if key == .escape, model.showing != nil { model.closeShowMe(); return nil }
        // In the Show Me pane, the arrow keys step through the figure.
        let focus = w.firstResponder as? NSView
        if let focus, sequence(first: focus, next: \.superview).contains(where: { $0 is FigureWeb }) { return e }
        let paged = model.settings.layout != .scroll
        // A list keeps ↑ and ↓ for moving through its rows.
        let list = focus is NSTableView
        // Scrolled, Space and Page Up/Down are the page's own; from the Contents list or a button they went nowhere,
        // so they take the page in front first.
        if !paged, let key, [.space, .pageUp, .pageDown].contains(key) {
            if focus?.isDescendant(of: view) != true { w.makeFirstResponder(view) }
            return e
        }
        let dir: Int? = switch key {
        case .right: 1
        case .left: -1
        case .space, .pageDown: paged ? 1 : nil
        case .pageUp: paged ? -1 : nil
        case .down: paged && !list ? 1 : nil
        case .up: paged && !list ? -1 : nil
        case .escape, nil: nil
        }
        guard let dir else { return e }
        dir > 0 ? model.next() : model.previous()
        return nil
    }
}

/// ⌘V with text to paste: over words selected it starts a question with that text, as a typed letter does.
private func pastesText(_ e: NSEvent, _ held: NSEvent.ModifierFlags) -> Bool {
    held == .command && e.charactersIgnoringModifiers == "v" && NSPasteboard.general.string(forType: .string) != nil
}

/// The keys typed over the page before the margin ask's field has the caret, handed to it in order once it has.
/// A ⌘V among them pastes: as a key alone it would go nowhere, since pasting is the Edit menu's.
@MainActor private final class TypedAhead {
    var keys: [NSEvent] = []
    var waiting: Bool { !keys.isEmpty }

    func start(_ first: NSEvent, in window: NSWindow) {
        keys = [first]
        Task { [weak self, weak window] in
            // The field takes the caret on SwiftUI's next update; a third of a second without it, the keys are let go.
            for _ in 0..<30 {
                try? await Task.sleep(for: .milliseconds(10))
                guard let self, let window else { return }
                if let field = window.firstResponder as? NSTextView {
                    let keys = self.keys
                    self.keys = []
                    for key in keys {
                        if pastesText(key, key.modifierFlags.intersection([.command, .option, .control, .shift])) { field.paste(nil) } else { field.keyDown(with: key) }
                    }
                    return
                }
            }
            self?.keys = []
        }
    }
}

/// The key codes the page keys answer to.
private enum Key: UInt16 {
    case space = 49, escape = 53, pageUp = 116, pageDown = 121, left = 123, right = 124, down = 125, up = 126
}

/// A trackpad swipe's fingers, read the same way over a book's page and a PDF's: which way they mean, how far they've
/// gone and how fast. What the page does about it is the page's own.
struct TrackpadSwipe {
    enum Axis { case none, across, down }
    private(set) var axis = Axis.none
    private(set) var moved = CGSize.zero
    private var turned = false
    private var samples: [(t: TimeInterval, dx: CGFloat)] = []

    /// How far an event moves the page: deltas that follow the fingers, whichever scroll direction the Mac is set to.
    static func delta(_ e: NSEvent) -> CGSize {
        let sign: CGFloat = e.isDirectionInvertedFromDevice ? 1 : -1
        return CGSize(width: e.scrollingDeltaX * sign, height: e.scrollingDeltaY * sign)
    }

    /// Adds a movement, and says whether it's the one that settles which way the fingers mean. That waits for 6 points
    /// (hysteresis).
    mutating func move(_ d: CGSize) -> Bool {
        moved.width += d.width; moved.height += d.height
        guard axis == .none, max(abs(moved.width), abs(moved.height)) > 6 else { return false }
        axis = abs(moved.width) >= abs(moved.height) ? .across : .down
        return true
    }

    /// Notes a movement across, for the speed: only the last tenth of a second counts.
    mutating func sample(_ dx: CGFloat, at time: TimeInterval) {
        samples.append((time, dx))
        samples.removeAll { time - $0.t > 0.1 }
    }

    /// The page an up or down swipe turns to, 1 on or -1 back, given once a swipe.
    mutating func turn() -> Int? {
        guard !turned, abs(moved.height) > 40 else { return nil }
        turned = true
        return moved.height < 0 ? 1 : -1
    }

    /// The fingers' speed across, in points a second.
    var velocity: CGFloat {
        guard let first = samples.first, let last = samples.last, last.t > first.t else { return 0 }
        return samples.dropFirst().reduce(0) { $0 + $1.dx } / CGFloat(last.t - first.t)
    }

    /// Which way they mean is open again: the fingers lifted, or the page couldn't follow them.
    mutating func rest() { axis = .none }
}

/// The clicks a page has had, to tell its own double-click from one whose first click went to another window: a cover
/// in the Library opens its book on one click, and the second click of a reader's habitual double-click landed on the
/// page that came forward, which took it as a double-click and selected the word under it.
struct Clicks {
    /// When the page last had a single click: the first click of any double- or triple-click of its own.
    private var first: TimeInterval?
    /// Whether the press under way, from its mouse-down to its mouse-up, is one the page leaves alone.
    private(set) var stray = false

    /// Notes a mouse-down, and says whether it is stray: a second or later click whose first click the page never had.
    /// Only the first is asked for, as WebKit takes a triple-click's second click before the view sees it.
    mutating func down(count: Int, at time: TimeInterval) -> Bool {
        if count == 1 { first = time }
        stray = count > 1 && !(first.map { time - $0 <= NSEvent.doubleClickInterval * Double(count - 1) } ?? false)
        return stray
    }
}
