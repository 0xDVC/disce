import AppKit
import SwiftUI

extension View {
    /// Books' boundless window: no toolbar strip and no hairline under it, and the window buttons and toolbar fade
    /// away while you read, coming back when the pointer reaches the top of the window. `pinned` keeps them showing
    /// (an open sidebar, which holds them). The title is drawn separately, by `quietTitle`, so it never fades.
    /// `away` hides the bar at once, for a space that takes over the window (it still comes back at the top).
    /// `fullScreen` gives the bar its background back: there it slides down over the page, as Books' does, and
    /// would otherwise lay its buttons and title on the words.
    func boundless(pinned: Bool = false, away: Bool = false, fullScreen: Bool = false) -> some View {
        toolbar(removing: .title)
            .toolbarBackgroundVisibility(fullScreen ? .visible : .hidden, for: .windowToolbar)
            .background(ChromeWatcher(pinned: pinned, away: away).frame(width: 0, height: 0))
    }

    /// Tells `action` whether this view's window is in full screen, now and each time it goes in or comes out.
    func onFullScreen(_ action: @escaping (Bool) -> Void) -> some View {
        background(FullScreenWatcher(action: action).frame(width: 0, height: 0))
    }

    /// The window's title, centred over this view in the title bar's band, in quiet grey: always there, never in the way.
    /// `clear` is how far it keeps from each side, so a long title gives way before the buttons it shares the band with.
    func quietTitle(_ title: Text, shown: Bool = true, clear: CGFloat = 110) -> some View {
        modifier(QuietTitle(title: title, shown: shown, clear: clear))
    }
}

private struct QuietTitle: ViewModifier {
    let title: Text
    let shown: Bool
    let clear: CGFloat
    @State private var band: CGFloat = 52

    func body(content: Content) -> some View {
        content.overlay(alignment: .top) {
            title
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .padding(.horizontal, clear)
                .frame(maxWidth: .infinity)
                .frame(height: band)
                .offset(y: -band)
                .opacity(shown ? 1 : 0)
                .animation(.easeOut(duration: 0.2), value: shown)
                .allowsHitTesting(false)
        }
        .onGeometryChange(for: CGFloat.self) { $0.safeAreaInsets.top } action: { if $0 > 0 { band = $0 } }
    }
}

private struct FullScreenWatcher: NSViewRepresentable {
    let action: (Bool) -> Void
    func makeNSView(context: Context) -> FullScreenView { FullScreenView() }
    func updateNSView(_ v: FullScreenView, context: Context) { v.action = action }
}

final class FullScreenView: NSView {
    var action: ((Bool) -> Void)?
    private var observers: [NSObjectProtocol] = []

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        observers.forEach(NotificationCenter.default.removeObserver)
        observers = []
        guard let w = window else { return }
        let tell: @MainActor () -> Void = { [weak self, weak w] in self?.action?(w?.styleMask.contains(.fullScreen) == true) }
        observers = [NSWindow.didEnterFullScreenNotification, NSWindow.didExitFullScreenNotification].map {
            NotificationCenter.default.addObserver(forName: $0, object: w, queue: .main) { _ in MainActor.assumeIsolated { tell() } }
        }
        DispatchQueue.main.async { tell() }
    }
}

private struct ChromeWatcher: NSViewRepresentable {
    let pinned: Bool
    let away: Bool
    func makeNSView(context: Context) -> ChromeView { ChromeView() }
    func updateNSView(_ v: ChromeView, context: Context) {
        v.pinned = pinned
        v.away = away
    }
    static func dismantleNSView(_ v: ChromeView, coordinator: ()) { v.stop() }
}

/// Watches the pointer in its window and fades the title bar (window buttons and toolbar together) in and out.
final class ChromeView: NSView {
    /// Pointer this close to the bottom of the title bar, or above, shows it.
    private static let reach: CGFloat = 10
    /// How long the bar lingers after the pointer leaves it.
    private static let linger: TimeInterval = 1.2

    var pinned = false {
        didSet { if pinned != oldValue { quiet(); glide(); pinned ? set(true) : later() } }
    }
    var away = false {
        didSet { if away, !oldValue { hide?.cancel(); set(false) } }
    }
    private var monitor: Any?
    private var observers: [NSObjectProtocol] = []
    private var hide: DispatchWorkItem?
    private var shown = true

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        stop()
        guard let w = window else { return }
        w.acceptsMouseMovedEvents = true
        // A boundless window keeps no strip for a tab bar: merged into tabs, or opened as one with Prefer Tabs set
        // to Always, the bar lay over the page and the title over the tabs. Books keeps its windows apart too.
        w.tabbingMode = .disallowed
        quiet()
        // SwiftUI builds the split view after the window appears.
        DispatchQueue.main.async { [weak self] in self?.quiet(); self?.noteButton() }
        // A window in the back keeps nothing showing; one coming to the front shows its bar, then lets it go.
        observers = [
            NotificationCenter.default.addObserver(forName: NSWindow.didResignKeyNotification, object: w, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.later() }
            },
            NotificationCenter.default.addObserver(forName: NSWindow.didBecomeKeyNotification, object: w, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.set(true); self?.later() }
            },
            // Full screen moves the title bar into a window of its own, which draws each column's separator anew.
            NotificationCenter.default.addObserver(forName: NSWindow.willEnterFullScreenNotification, object: w, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.quiet() }
            },
            NotificationCenter.default.addObserver(forName: NSWindow.didEnterFullScreenNotification, object: w, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.quiet(); self?.set(true)
                    // The toolbar's window is built as full screen settles.
                    DispatchQueue.main.async { [weak self] in self?.clearFullScreenBar() }
                }
            },
            NotificationCenter.default.addObserver(forName: NSWindow.didExitFullScreenNotification, object: w, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.quiet() }
            },
        ]
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.mouseMoved, .leftMouseDragged, .scrollWheel]) { [weak self] e in
            self?.moved(e)
            return e
        }
        later()
    }

    /// No hairline under the title bar, anywhere: the window's own, and the one each split view column can draw
    /// (macOS 26 draws the columns' in full screen even with the window's off).
    private func quiet() {
        guard let w = window else { return }
        w.titlebarSeparatorStyle = .none
        var views: [NSView] = w.contentView.map { [$0] } ?? []
        while let v = views.popLast() {
            if let split = v as? NSSplitView, let c = split.delegate as? NSSplitViewController {
                c.splitViewItems.forEach { $0.titlebarSeparatorStyle = .none }
            }
            views += v.subviews
        }
    }

    /// Where the sidebar button sat last, in the window: at the sidebar's far edge, or beside the window buttons.
    private var buttonX: CGFloat?

    /// The sidebar button: the first item in the window's toolbar, wherever macOS has put it.
    private var sidebarButton: NSView? {
        guard let bar else { return nil }
        var views = bar.subviews, items: [NSView] = []
        while let v = views.popLast() {
            if String(describing: type(of: v)).contains("PlatterView") { items.append(v) } else { views += v.subviews }
        }
        return items.min { $0.convert($0.bounds, to: nil).minX < $1.convert($1.bounds, to: nil).minX }
    }

    private func noteButton() {
        buttonX = sidebarButton.map { $0.convert($0.bounds, to: nil).minX }
    }

    /// The sidebar opened or closed and macOS has moved its button between the sidebar's edge and the window buttons.
    /// It moves at once; this carries it there instead, from where it was, on a spring the length of the sidebar's slide.
    private func glide(retry: Bool = true) {
        guard let b = sidebarButton, let old = buttonX else { return noteButton() }
        let now = b.convert(b.bounds, to: nil).minX
        guard abs(old - now) > 1 else {
            // Not moved yet: macOS lays the toolbar out on the next pass.
            if retry { DispatchQueue.main.async { [weak self] in self?.glide(retry: false) } }
            return
        }
        buttonX = now
        // Closing needs no help: the button rides the sidebar's edge as it slides shut, into its place by the
        // window buttons. Opening, macOS would jump it to the far edge; that is the move this smooths.
        guard pinned, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion, let parent = b.superview else { return }
        // The frame itself moves, not a transform over it: Liquid Glass draws the capsule at the button's real frame.
        let end = b.frame.origin
        b.setFrameOrigin(NSPoint(x: end.x + parent.convert(NSPoint(x: old - now, y: 0), from: nil).x
                                    - parent.convert(NSPoint.zero, from: nil).x, y: end.y))
        NSAnimationContext.runAnimationGroup { c in
            c.duration = 0.35
            // Arrives as the sidebar does: quick out of the start, settling gently, no overshoot.
            c.timingFunction = CAMediaTimingFunction(controlPoints: 0.32, 0.72, 0, 1)
            b.animator().setFrameOrigin(end)
        }
    }

    /// Full screen keeps the toolbar in a window of its own, which slides down with the menu bar, and macOS paints its
    /// title bar solid white with an edge blur: a pale band over the sidebar's glass and the page. Clearing both lets
    /// them run up under the buttons. AppKit can paint them back, so this runs each time the bar comes down.
    private func clearFullScreenBar() {
        for w in NSApp.windows where String(describing: type(of: w)) == "NSToolbarFullScreenWindow" {
            var views: [NSView] = w.contentView.map { [$0] } ?? []
            while let v = views.popLast() {
                if String(describing: type(of: v)) == "NSTitlebarBackgroundView" {
                    v.layer?.backgroundColor = .clear
                    v.subviews.filter { String(describing: type(of: $0)) == "NSScrollPocket" }.forEach { $0.isHidden = true }
                } else {
                    views += v.subviews
                }
            }
        }
    }

    func stop() {
        if let m = monitor { NSEvent.removeMonitor(m) }
        monitor = nil
        observers.forEach(NotificationCenter.default.removeObserver)
        observers = []
        hide?.cancel()
        bar?.alphaValue = 1
    }

    /// The title bar's container: it holds the window buttons and the toolbar, so one fade covers both.
    private var bar: NSView? {
        var v = window?.standardWindowButton(.closeButton)?.superview
        while let s = v, !String(describing: type(of: s)).contains("TitlebarContainer") { v = s.superview }
        return v ?? window?.standardWindowButton(.closeButton)?.superview
    }

    private func moved(_ e: NSEvent) {
        // Events in a popover or menu belong to another window: whatever opened it stays put.
        guard let w = window, e.window === w else { return }
        // Dragging the sidebar wider or narrower carries its button along; note where it ends up.
        if e.type == .leftMouseDragged { DispatchQueue.main.async { [weak self] in self?.noteButton() } }
        if e.type != .scrollWheel, e.locationInWindow.y >= w.contentLayoutRect.maxY - Self.reach {
            if w.styleMask.contains(.fullScreen) { clearFullScreenBar() }
            set(true)
        } else {
            later()
        }
    }

    private func later() {
        hide?.cancel()
        guard !pinned else { return }
        let work = DispatchWorkItem { [weak self] in self?.set(false) }
        hide = work
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.linger, execute: work)
    }

    private func set(_ on: Bool) {
        // Full screen hides and shows the bar itself, sliding it down with the menu bar; fading it too would fight that.
        let on = on || window?.styleMask.contains(.fullScreen) == true
        if on { hide?.cancel() }
        guard on != shown, let bar, !(pinned && !on) else { return }
        shown = on
        // It arrives quickly, because the pointer asked for it, and leaves gently, because nobody did.
        NSAnimationContext.runAnimationGroup { c in
            c.duration = on ? 0.15 : 0.4
            c.timingFunction = on ? CAMediaTimingFunction(controlPoints: 0.23, 1, 0.32, 1) : CAMediaTimingFunction(name: .easeInEaseOut)
            bar.animator().alphaValue = on ? 1 : 0
        }
    }
}
