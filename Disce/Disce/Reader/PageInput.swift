import AppKit
import PDFKit

/// The page keys, wherever focus is in the reader window (the page, the Contents list, a toolbar button): ← and →
/// turn a page in every layout; Space, ↑ ↓ and Page Up/Down turn one in the paged layouts and scroll in Scroll; Esc
/// closes an open figure or the Show Me pane. Typing in a field, a held modifier, the practice space and the Show Me
/// pane keep their keys.
func pageKeys(_ model: ReaderModel, in view: NSView) -> Any? {
    NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak view, weak model] e in
        guard let view, let model, let w = view.window, e.window === w, !model.covered,
              !(w.firstResponder is NSText) else { return e }
        // ⇧ and an arrow change the words selected on a PDF page, with their capsule showing or closed by a scroll; the
        // page script does it for a book.
        if e.modifierFlags.intersection([.command, .option, .control, .shift]) == .shift, (123...126).contains(e.keyCode),
           model.pdf != nil {
            return model.pdfExtend(e.keyCode) ? nil : e
        }
        guard e.modifierFlags.intersection([.command, .option, .control, .shift]).isEmpty else { return e }
        // Esc puts away an open note, an open figure, then the Show Me pane.
        if e.keyCode == 53, model.openMark != nil { model.openMark = nil; return nil }
        if e.keyCode == 53, model.figure != nil { model.closeFigure(); return nil }
        if e.keyCode == 53, model.showing != nil { model.closeShowMe(); return nil }
        // In the Show Me pane, the arrow keys step through the figure.
        var v = w.firstResponder as? NSView
        while let x = v { if x is FigureWeb { return e }; v = x.superview }
        let paged = model.settings.layout != .scroll
        // A list keeps ↑ and ↓ for moving through its rows.
        let list = w.firstResponder is NSTableView
        // Scrolled, Space and Page Up/Down are the page's own; from the Contents list or a button they went nowhere,
        // so they take the page in front first.
        if !paged, [49, 116, 121].contains(e.keyCode) {
            var v = w.firstResponder as? NSView
            while let x = v, x !== view { v = x.superview }
            if v == nil { w.makeFirstResponder(view) }
            return e
        }
        let dir: Int? = switch e.keyCode {
        case 124: 1
        case 123: -1
        case 49, 121: paged ? 1 : nil
        case 116: paged ? -1 : nil
        case 125: paged && !list ? 1 : nil
        case 126: paged && !list ? -1 : nil
        default: nil
        }
        guard let dir else { return e }
        dir > 0 ? model.next() : model.previous()
        return nil
    }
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
