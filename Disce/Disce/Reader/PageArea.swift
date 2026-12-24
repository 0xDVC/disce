import SwiftUI

// MARK: - Page

/// Where scrolling words pass under the title bar: solid paper under the buttons so no line shows through them, then
/// a short fade into the page.
struct BarFade: View {
    let paper: Color

    var body: some View {
        let bar = PageArea.bar
        LinearGradient(stops: [.init(color: paper, location: bar / (bar + 24)), .init(color: paper.opacity(0), location: 1)],
                       startPoint: .top, endPoint: .bottom)
            .frame(height: bar + 24)
            .allowsHitTesting(false)
    }
}

struct PageArea: View {
    @Bindable var model: ReaderModel
    /// In full screen the toolbar slides down over the page only when the pointer reaches the top, so a scrolling
    /// page needs no band of paper kept clear for it.
    var fullScreen = false
    /// The title bar's height: the page, and the Show Me pane beside it, run up under it.
    nonisolated static let bar: CGFloat = 52
    /// Why Show Me just stopped on this book, said for a few seconds each time it tries and is refused.
    @State private var stopped: ShowMeStatus.Stop?
    /// What came of the figure he last asked for, said for a few seconds.
    @State private var asked: ShowMeStatus.Asked?
    /// He just saved words for later, said for a moment.
    @State private var savedLater = false
    /// The pointer is moving over the page.
    @State private var pointing = false
    @State private var rest = Rest()

    var body: some View {
        GeometryReader { geo in
            let paged = model.settings.layout != .scroll && model.pdf == nil
            let side = paged ? max(40, geo.size.width * 0.085) : 0
            // The page runs up under the title bar: a page of text starts just below its buttons, and a scrolling
            // book passes beneath them and fades out into the paper.
            let bar = Self.bar
            ZStack(alignment: .topLeading) {
                model.paper.ignoresSafeArea()
                Group {
                    if model.pdf != nil { PDFPageView(model: model, top: bar) } else { BookWebView(model: model) }
                }
                // Each column keeps a strip at its right for note marks (STRIP in the page's script), so the page
                // moves right by half of it to keep the text centred.
                .padding(.leading, side + (paged ? 12 : 0))
                .padding(.trailing, side - (paged ? 12 : 0))
                .padding(.top, paged ? max(0, bar - 4) : 0)
                // PDFKit sets a two-page spread on its view's bottom edge with nothing under it, where it would stand
                // on the window's rounded edge and look cut off; lifted, it keeps a few points of paper below.
                // A page of text ends high enough for the notices at its foot to float clear of the window's edge
                // without covering the last line; it nearly matches the margin above.
                .padding(.bottom, paged ? 44 : model.pdf != nil && model.settings.layout == .two ? 12 : 0)

                // A zoomed PDF page scrolls under the bar too, in every layout.
                if (model.settings.layout == .scroll || (model.pdf != nil && model.pdfZoom > 1.01)) && !fullScreen {
                    BarFade(paper: model.paper)
                }

                if paged {
                    TurnZone(dir: -1, model: model, shown: pointing && (model.spine > 0 || model.page > 0))
                        .frame(width: side, height: geo.size.height)
                    // Turned past the last page, the book is finished, so this arrow is always there.
                    // It stops where the page does, so a note's mark at the page's right edge takes its own clicks.
                    TurnZone(dir: 1, model: model, shown: pointing)
                        .frame(width: side - 12, height: geo.size.height).offset(x: geo.size.width - side + 12)
                }
                if paged, model.invite == nil, model.said == nil, model.endAt == nil, stopped == nil, asked == nil, !savedLater, !model.offersHoles {
                    PageFoot(model: model, detail: pointing)
                        .frame(width: geo.size.width - side * 2).offset(x: side, y: geo.size.height - 30)
                }
                if paged, model.stops.count > 1 {
                    PageSlider(model: model, shown: pointing)
                        .frame(width: geo.size.width - side * 2).offset(x: side, y: geo.size.height - PageSlider.height)
                }
                // After a jump, the way back to where he was stays in view at the foot's left, as in Books, with the
                // page it returns to, until he's back or reading on from where he landed.
                if model.back != nil, !model.covered {
                    BackButton(model: model)
                        .position(x: max(side, 24) + 6, y: geo.size.height - 23)
                        .transition(.opacity)
                }
                // After a section: an offer, never a takeover. It sits at the page's foot until taken or put off,
                // and comes and goes by itself. It takes the page number's place, on the line every notice at the
                // page's foot stands on: off the window's edge, and in the margin under the words.
                CheckOffer(model: model)
                    .position(x: geo.size.width / 2, y: geo.size.height - 40)
                // Turned on past the last page: the book is finished. It stays while he's on that page, so it takes
                // the page number's place, as the offer to check does. Still Reading is the way back, for a look at
                // the end that wasn't the end.
                if model.endAt != nil, model.invite == nil, model.removed == nil, model.said == nil {
                    HStack(spacing: 8) {
                        Image(systemName: "checkmark.circle.fill").font(.system(size: 14)).foregroundStyle(Color.coral)
                        Text("You\u{2019}ve finished the book").font(.system(size: 13, weight: .medium))
                        Button("Still Reading") { model.keepReading() }
                            .buttonStyle(.coralLink).font(.system(size: 13, weight: .semibold))
                            .padding(.leading, 4)
                        if !model.holes.isEmpty {
                            Button("What You Saved") { model.openHoles() }
                                .buttonStyle(.coralLink).font(.system(size: 13, weight: .semibold))
                                .padding(.leading, 4)
                        }
                    }
                    .padding(.horizontal, 14).frame(height: 30)
                    .glassEffect(.regular, in: .capsule)
                    .position(x: geo.size.width / 2, y: geo.size.height - 40)
                    .transition(.opacity.combined(with: .offset(y: 10)).combined(with: .scale(scale: 0.96)))
                }
                if savedLater {
                    Text("Saved for the end of this section").font(.system(size: 13, weight: .medium))
                        .padding(.horizontal, 14).frame(height: 34)
                        .glassEffect(.regular, in: .capsule)
                        .position(x: geo.size.width / 2, y: geo.size.height - 40)
                        .transition(.opacity.combined(with: .offset(y: 8)))
                }
                // A section is done, and he saved things on the way: offered here, opened only when he takes it.
                if model.offersHoles, !savedLater, asked == nil, stopped == nil, model.endAt == nil, model.removed == nil, model.said == nil {
                    HStack(spacing: 6) {
                        Button { model.openHoles() } label: {
                            Text(model.holes.count == 1 ? "Look into what you saved" : "Look into one of \(model.holes.count) things you saved")
                                .font(.system(size: 13, weight: .medium))
                                .padding(.horizontal, 18).frame(height: 40).contentShape(Capsule())
                                .glassEffect(.regular, in: .capsule)
                        }
                        .buttonStyle(Pressed(scale: 0.97))
                        Button { model.closeHoles() } label: {
                            Image(systemName: "xmark").font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary)
                                .frame(width: 40, height: 40).contentShape(Circle())
                                .glassEffect(.regular, in: .circle)
                        }
                        .buttonStyle(Pressed()).help("Next Section").accessibilityLabel("Next Section")
                    }
                    .position(x: geo.size.width / 2, y: geo.size.height - 40)
                    .transition(.opacity.combined(with: .offset(y: 8)))
                }
                if model.removed != nil {
                    HStack(spacing: 10) {
                        Text("Highlight removed").font(.system(size: 13))
                        Button("Undo") { model.undoRemove() }.buttonStyle(.coralLink).font(.system(size: 13, weight: .semibold))
                    }
                    .padding(.horizontal, 16).frame(height: 36)
                    .glassEffect(.regular, in: .capsule)
                    .position(x: geo.size.width / 2, y: geo.size.height - 40)
                    .transition(.opacity.combined(with: .offset(y: 8)))
                }
                if let s = model.said, model.removed == nil, model.invite == nil {
                    // What the new highlight told the tutor, or that a copy was made, in the same place as Highlight
                    // Removed. One that follows another closely changes it where it is.
                    HStack(spacing: 8) {
                        if let m = s.meaning { MeaningDot(meaning: m, size: 16).modifier(Beat(on: s.id)) }
                        Text(s.text).font(.system(size: 13, weight: .medium))
                    }
                    .padding(.horizontal, 14).frame(height: 34)
                    .glassEffect(.regular, in: .capsule)
                    .position(x: geo.size.width / 2, y: geo.size.height - 40)
                    .transition(.opacity.combined(with: .offset(y: 8)))
                }
                if let a = asked, model.said == nil, model.removed == nil, model.invite == nil, model.endAt == nil {
                    askedNotice(a)
                        .padding(.horizontal, 14).padding(.vertical, 7)
                        .glassEffect(.regular, in: .capsule)
                        .frame(maxWidth: min(520, geo.size.width - 32))
                        .position(x: geo.size.width / 2, y: geo.size.height - 40)
                        .transition(.opacity.combined(with: .offset(y: 8)))
                }
                if let s = stopped, asked == nil, model.said == nil, model.removed == nil, model.invite == nil, model.endAt == nil {
                    HStack(spacing: 8) {
                        Image(systemName: "exclamationmark.circle").font(.system(size: 13)).foregroundStyle(.secondary)
                        Text("Show Me stopped: \(s.brief)").font(.system(size: 13, weight: .medium))
                        SettingsButton { Text("Settings") }
                            .buttonStyle(.coralLink).font(.system(size: 13, weight: .semibold))
                            .padding(.leading, 4)
                    }
                    .padding(.horizontal, 14).frame(height: 30)
                    .glassEffect(.regular, in: .capsule)
                    .position(x: geo.size.width / 2, y: geo.size.height - 40)
                    .transition(.opacity.combined(with: .offset(y: 8)))
                }
            }
            // The page falls back as practice frosts over it. Inside the reader, not around it: around it, the
            // transform keeps the page from reaching up under the title bar, so the book lays out again 52 points
            // shorter beneath practice and comes back a page earlier.
            .scaleEffect(model.receded ? 0.96 : 1)
            .blur(radius: model.receded ? 8 : 0)
        }
        // As in Books, moving the pointer over the page brings out the arrows at its sides and the rest of its foot,
        // and they go once it rests.
        .onContinuousHover { phase in
            switch phase {
            case .active:
                if !pointing { pointing = true }
                rest.after(2) { pointing = false }
            case .ended:
                rest.cancel()
                pointing = false
            }
        }
        .animation(.easeOut(duration: 0.25), value: pointing)
        .onChange(of: ShowMeStatus.shared.stop) { _, stop in
            guard let stop, stop.book == model.record.id, FigureWriter.on else { return }
            stopped = stop
        }
        .task(id: stopped?.at) {
            guard stopped != nil else { return }
            try? await Task.sleep(for: .seconds(6))
            stopped = nil
        }
        .animation(.smooth(duration: 0.25), value: stopped)
        .onChange(of: ShowMeStatus.shared.asked[model.record.id]) { _, a in asked = a }
        .task(id: asked) {
            guard let a = asked else { return }
            let ready = if case .ready = a { true } else { false }
            try? await Task.sleep(for: .seconds(ready ? 15 : 6))
            if !Task.isCancelled { asked = nil }
        }
        .animation(.smooth(duration: 0.25), value: asked)
        .task(id: model.savedLater) {
            guard model.savedLater > 0 else { return }
            savedLater = true
            try? await Task.sleep(for: .seconds(1.8))
            if !Task.isCancelled { savedLater = false }
        }
        .animation(.smooth(duration: 0.2), value: savedLater)
        .animation(.smooth(duration: 0.3), value: model.offersHoles)
        // Left alone, the offer goes and he is reading; the next section's end brings it back.
        .task(id: model.offersHoles) {
            guard model.offersHoles else { return }
            try? await Task.sleep(for: .seconds(30))
            if !Task.isCancelled { model.closeHoles() }
        }
        .ignoresSafeArea(edges: .top)
        .animation(.smooth(duration: 0.2), value: model.removed?.id)
        .animation(.smooth(duration: 0.2), value: model.said)
        .animation(.smooth(duration: 0.3), value: model.invite)
        .animation(.smooth(duration: 0.3), value: model.endAt)
        .animation(.smooth(duration: 0.2), value: model.back == nil)
        .animation(.smooth(duration: 0.22), value: model.openMark)
    }

    /// A figure takes a minute or more, so the notice says so and goes; it comes back when the figure is ready to open.
    private func askedNotice(_ a: ShowMeStatus.Asked) -> some View {
        HStack(spacing: 8) {
            switch a {
            case .drawing:
                ProgressView().controlSize(.mini)
                Text("Drawing it. Read on, it takes about a minute")
            case .ready(let id):
                Text("Your figure is ready")
                Button("Show Me") { asked = nil; model.openShowMe(id) }
                    .buttonStyle(.coralLink).fontWeight(.semibold).padding(.leading, 4)
            case .nothing(let why):
                Text(why.isEmpty ? "Nothing here to set in motion" : why).lineLimit(2)
            case .failed(let why):
                Text(why.map { "Couldn\u{2019}t draw it: \($0)" } ?? "Couldn\u{2019}t draw that one")
                if why != nil {
                    SettingsButton { Text("Settings") }.buttonStyle(.coralLink).fontWeight(.semibold).padding(.leading, 4)
                }
            }
        }
        .font(.system(size: 13, weight: .medium))
    }

    private func clamp(_ v: CGFloat, _ lo: CGFloat, _ hi: CGFloat) -> CGFloat { max(lo, min(max(lo, hi), v)) }
}

/// A margin beside the page that turns it when clicked. While the pointer moves over the page it shows its arrow, as
/// Books does, and the arrow darkens under the pointer.
private struct TurnZone: View {
    let dir: Int
    let model: ReaderModel
    let shown: Bool
    @State private var over = false

    var body: some View {
        Color.clear.contentShape(Rectangle())
            .overlay {
                Image(systemName: dir > 0 ? "chevron.compact.right" : "chevron.compact.left")
                    .font(.system(size: 30, weight: .light))
                    .foregroundStyle(over ? .primary : .secondary)
                    .opacity(shown ? 1 : 0)
                    .allowsHitTesting(false)
            }
            .onHover { over = $0 }
            .onTapGesture { dir > 0 ? model.next() : model.previous() }
            .accessibilityElement()
            .accessibilityLabel(dir > 0 ? "Next Page" : "Previous Page")
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { dir > 0 ? model.next() : model.previous() }
    }
}

/// The foot of a book's page, as Books has it: the printed page under each page, and while the pointer moves, where
/// that is in the book and how many pages are left in this section. A spread that starts and ends on the same printed
/// page shows its number once, in the middle.
private struct PageFoot: View {
    let model: ReaderModel
    let detail: Bool
    /// The gap between pages side by side; the page script's own.
    private static let gap: CGFloat = 64

    var body: some View {
        GeometryReader { geo in
            let first = model.pageLabel, last = model.lastPageLabel
            let pageWidth = (geo.size.width - Self.gap) / 2
            ZStack(alignment: .topLeading) {
                if model.sideBySide == 2, let first, let last, last != first {
                    number(first).frame(width: pageWidth)
                    number(last).frame(width: pageWidth).offset(x: pageWidth + Self.gap)
                } else if let first {
                    number(first).frame(width: geo.size.width)
                }
                if detail, let left = model.pagesLeftInSection {
                    Text(left == 0 ? "Last page in chapter" : left == 1 ? "1 page left in chapter" : "\(left) pages left in chapter")
                        .frame(width: geo.size.width, alignment: .trailing)
                        .transition(.opacity)
                }
            }
            .font(.system(size: 11)).monospacedDigit().foregroundStyle(.tertiary)
            .lineLimit(1)
        }
        .frame(height: 14)
        .allowsHitTesting(false)
    }

    /// A printed page number, given the book's length while the pointer moves, as in "12 of 240". It changes at once:
    /// centred, a fade from "12" to "12 of 240" would lay the two over each other.
    private func number(_ label: String) -> some View {
        let total = detail && Int(label) != nil ? model.printedPages : nil
        return Text(total.map { "\(label) of \($0)" } ?? label).contentTransition(.identity).transaction { $0.animation = nil }
    }
}

/// Back to the place a jump left, named by its page: "↺ 36".
private struct BackButton: View {
    let model: ReaderModel
    @State private var over = false

    var body: some View {
        let name = model.backLabel.map { "Back to Page \($0)" } ?? "Back"
        Button { model.goBack() } label: {
            HStack(spacing: 5) {
                Image(systemName: "arrow.uturn.backward.circle.fill").font(.system(size: 14))
                if let l = model.backLabel { Text(l).font(.system(size: 12)).monospacedDigit() }
            }
            .foregroundStyle(over ? .primary : .secondary)
            .padding(.horizontal, 6).frame(height: 24).contentShape(Rectangle())
        }
        .buttonStyle(Pressed())
        .fixedSize()
        .onHover { over = $0 }
        .help(name)
        .accessibilityLabel(name)
    }
}

/// Moving through the book, as Books does along its window's foot: a thumb where this page sits in the whole book,
/// out while the pointer moves. Dragging it names the chapter and page it would open, and letting go opens it. The
/// page loads only then, so a long drag through the book costs nothing on the way.
private struct PageSlider: View {
    let model: ReaderModel
    let shown: Bool
    static let height: CGFloat = 16
    private static let thumb: CGFloat = 22
    /// The stop under the thumb while it's dragged.
    @State private var drag: Int?
    /// The stop let go at, held until the page gets there, so the thumb doesn't spring back meanwhile.
    @State private var landing: Int?
    @State private var over = false

    var body: some View {
        GeometryReader { geo in
            let n = model.stops.count
            let run = geo.size.width - Self.thumb
            let at = drag ?? landing ?? model.stopIndex ?? 0
            let x = CGFloat(at) / CGFloat(max(1, n - 1)) * run
            ZStack(alignment: .leading) {
                Capsule().fill(.primary.opacity(0.08)).frame(height: 2)
                Capsule().fill(.primary.opacity(drag != nil || over ? 0.5 : 0.28))
                    .frame(width: Self.thumb, height: 6).offset(x: x)
                if let d = drag {
                    bubble(model.stops[d])
                        // Above the page numbers, which stay in view to say where he is now.
                        .position(x: min(max(x + Self.thumb / 2, 110), geo.size.width - 110), y: -44)
                        .transition(.opacity)
                }
            }
            .frame(maxHeight: .infinity)
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0)
                .onChanged { v in
                    drag = Int(((v.location.x - Self.thumb / 2) / max(1, run) * CGFloat(n - 1)).rounded())
                        .clamped(0, n - 1)
                }
                .onEnded { _ in
                    if let d = drag { landing = d; model.go(stop: d) }
                    drag = nil
                })
            .accessibilityElement()
            .accessibilityLabel("Place in Book")
            .accessibilityValue(label(model.stops[min(at, n - 1)]))
            .accessibilityAdjustableAction { dir in
                model.go(stop: (at + (dir == .increment ? 1 : -1)).clamped(0, n - 1))
            }
        }
        .frame(height: Self.height)
        .opacity(shown || drag != nil ? 1 : 0)
        .allowsHitTesting(shown || drag != nil)
        .onHover { over = $0 }
        .onChange(of: model.stopIndex) { landing = nil }
        .animation(.easeOut(duration: 0.15), value: drag != nil)
    }

    /// The chapter a stop is in, and its printed page.
    private func bubble(_ stop: PageJump) -> some View {
        VStack(spacing: 1) {
            if let title = model.chapter(of: stop) {
                Text(title).font(.system(size: 12, weight: .medium)).lineLimit(1)
            }
            if !stop.label.isEmpty {
                Text(label(stop)).font(.system(size: 11)).monospacedDigit().foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, 12).padding(.vertical, 6)
        .glassEffect(.regular, in: RoundedRectangle(cornerRadius: Corner.card, style: .continuous))
        .frame(maxWidth: 220)
        .fixedSize(horizontal: false, vertical: true)
        .allowsHitTesting(false)
    }

    private func label(_ stop: PageJump) -> String {
        guard !stop.label.isEmpty else { return model.chapter(of: stop) ?? "" }
        return Int(stop.label) != nil ? model.printedPages.map { "\(stop.label) of \($0)" } ?? stop.label : stop.label
    }
}

private extension Int {
    func clamped(_ lo: Int, _ hi: Int) -> Int { Swift.max(lo, Swift.min(hi, self)) }
}

/// Runs something once the pointer has rested for a while; each move puts it off again. A task, not a
/// DispatchWorkItem: a cancelled work item stays queued holding its action, and with it the page and its book, so a
/// closed reader window would never let go of its book.
@MainActor private final class Rest {
    private var work: Task<Void, Never>?

    func after(_ seconds: TimeInterval, _ action: @escaping @MainActor () -> Void) {
        work?.cancel()
        work = Task { @MainActor in
            try? await Task.sleep(for: .seconds(seconds))
            if !Task.isCancelled { action() }
        }
    }

    func cancel() { work?.cancel(); work = nil }
}

/// The notice's dot beats once when another highlight is made while it's still up.
private struct Beat: ViewModifier {
    let on: UUID
    @Environment(\.accessibilityReduceMotion) private var reduce

    func body(content: Content) -> some View {
        content.phaseAnimator([1, 1.25], trigger: on) { dot, scale in
            dot.scaleEffect(reduce ? 1 : scale)
        } animation: { _ in .easeOut(duration: 0.1) }
    }
}
