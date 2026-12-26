import SwiftUI

/// The margin ask: one piece of glass beside the words it's about. It opens as a field beside the words selected,
/// becomes his question while the book thinks, then the exchange, and folds into the passage's dot when put away.
/// It is one rectangle throughout, moving and changing shape on one spring; only what's inside it changes, each
/// face laid out at its own final width so its words never rewrap while the glass moves around them.
struct AskGlass: View {
    let model: ReaderModel
    let size: CGSize
    let hits: HitFrames

    /// What the glass shows. It lags the model by the moment the answer is held in its thinking shape.
    private enum Face: Equatable { case none, field, thinking(UUID), answer(UUID) }

    @State private var face: Face = .none
    @State private var frame: CGRect = .zero
    @State private var corner: CGFloat = 22
    @State private var shown = false
    @State private var text = ""
    @State private var hovered: Meaning?
    /// The field's words, measured, so the glass grows a line at a time.
    @State private var typed: CGFloat = 19
    /// The exchange at its full height, and the answer's pebbles' row, measured.
    @State private var answered: CGFloat = 120
    @State private var row: CGFloat = 32
    @State private var fieldRow: CGFloat = 32
    /// Answers whose Beyond the Book he opened.
    @State private var wider: Set<UUID> = []
    @State private var hold: Task<Void, Never>?
    /// Where the glass would start from beside the words, and where its dot is: the model has let go of the words
    /// by the time the glass folds, so the view keeps them.
    @State private var towards: CGRect = .zero
    @State private var dot: CGPoint?
    @State private var turned = Date.distantPast
    @State private var laid = ""
    @Environment(\.accessibilityReduceMotion) private var reduce
    @Environment(\.accessibilityReduceTransparency) private var solid

    private static var k: Double { AskTiming.k }
    private var spring: Animation? { reduce ? nil : .spring(duration: 0.36 * Self.k, bounce: 0) }
    private static let ghost = "\u{2014} Ask the Book"
    private static let font = NSFont.systemFont(ofSize: 16)

    var body: some View {
        let stage = model.askStage
        let place = model.askPlace(in: size)
        let goal = place.map { goal(for: face, in: $0) }
        ZStack(alignment: .topLeading) {
            Color.clear
            GlassEffectContainer(spacing: 6) {
                ZStack(alignment: .topLeading) {
                    panel
                        .frame(width: max(1, frame.width), height: max(1, frame.height), alignment: .topLeading)
                        // Measured before it's placed: a placed view fills the layer, and the glass took every click
                        // on the page, so a click away left the words selected and the glass up.
                        .hitFrame(hits, .glass)
                        .position(x: frame.midX, y: frame.midY)
                    if face == .field, stage != .hidden, text.isEmpty, shown, let place {
                        pebbles(place)
                    }
                    if case .answer(let id) = face, stage == .answer(id), shown, let last = model.talks[id]?.last,
                       last.failed || !last.answer.isEmpty, model.thinking != id, laid == pebbleKey {
                        answerPebbles(last)
                    }
                }
            }
            // An answer on its way, the first or a follow-up: light turns round the glass's edge. Outside the glass,
            // which would take its colour out as it does its own words'.
            if busy, !reduce {
                GlassEdgeLight(corner: corner)
                    .frame(width: max(1, frame.width), height: max(1, frame.height))
                    .position(x: frame.midX, y: frame.midY)
                    .transition(.opacity.animation(.easeInOut(duration: 0.35 * Self.k)))
            }
        }
        .frame(width: size.width, height: size.height, alignment: .topLeading)
        .opacity(shown ? 1 : 0)
        .allowsHitTesting(shown && stage != .hidden)
        .onAppear { change(from: .hidden, to: stage) }
        .onChange(of: stage) { old, new in change(from: old, to: new) }
        .onChange(of: goal?.rect) { refollow() }
        // Its own change too: reopened from its dot, the answer measures itself only once the glass is up.
        .onChange(of: answered) { refollow() }
        // An answer's pebbles wait for the glass to have measured it, then drop in where it will end, rather than
        // appearing under the glass's old foot and riding down the page as it grows.
        .task(id: pebbleKey) {
            try? await Task.sleep(for: .seconds(0.12 * Self.k))
            if !Task.isCancelled { laid = pebbleKey }
        }
        .onChange(of: model.page) { turned = .now }
        .onChange(of: model.spine) { turned = .now }
    }

    // MARK: - Shapes

    private struct Goal: Equatable { var rect: CGRect; var corner: CGFloat }

    /// The widest the glass may be: its design width, or the page less 12 pt each side on a narrow one. Every face
    /// and pebble row is laid out at this, so nothing hangs outside a glass the page squeezed.
    private func fit(_ w: CGFloat) -> CGFloat { min(w, max(200, size.width - 24)) }
    private var fieldWidth: CGFloat {
        guard !text.isEmpty else { return fit(300) }
        return fit(min(384, max(300, Self.width(text) + Self.width(Self.ghost) + 90)))
    }
    private var answerWidth: CGFloat { fit(AskPlace.answerWidth) }
    private var fieldHeight: CGFloat { max(44, typed + 25) }
    private func question(_ id: UUID) -> String { model.talks[id]?.last?.question ?? "" }
    private func thinkWidth(_ id: UUID) -> CGFloat { fit(min(384, max(130, Self.width(question(id)) + 42))) }

    private static func width(_ s: String) -> CGFloat {
        ceil((s as NSString).size(withAttributes: [.font: font, .kern: -0.1]).width)
    }

    /// The pebbles' room under the glass: a column beside the words, a row under or over them. Kept while he types and
    /// they're hidden, so the field doesn't drop at the foot of the page.
    private func reserve(_ place: AskPlace) -> CGFloat {
        switch face {
        case .field: [.right, .left].contains(place.side) ? 119 : fieldRow + 9
        // Kept while an answer is coming and its pebbles are away, so the glass doesn't jump.
        case .answer: row + 9
        case .none, .thinking: 0
        }
    }

    private func answerHeight(_ place: AskPlace) -> CGFloat {
        min(answered, place.maxHeight(reserve: reserve(place)))
    }

    private func goal(for face: Face, in place: AskPlace) -> Goal {
        let (w, h, c): (CGFloat, CGFloat, CGFloat) = switch face {
        case .none, .field: (fieldWidth, fieldHeight, 22)
        case .thinking(let id): (thinkWidth(id), 44, 22)
        case .answer: (answerWidth, answerHeight(place), 28)
        }
        return Goal(rect: place.frame(CGSize(width: w, height: h), reserve: reserve(place)), corner: c)
    }

    /// Where the glass comes from beside the words, and goes back to when put away unasked: a little narrower and
    /// shorter, moved towards them.
    private func start(_ r: CGRect, side: AskPlace.Side) -> CGRect {
        let w = r.width * 0.86, h: CGFloat = 36
        return switch side {
        case .right: CGRect(x: r.minX - 22, y: r.minY + 4, width: w, height: h)
        case .left: CGRect(x: r.maxX + 22 - w, y: r.minY + 4, width: w, height: h)
        case .below: CGRect(x: r.minX, y: r.minY - 12, width: w, height: h)
        case .above, .foot: CGRect(x: r.minX, y: r.maxY + 12 - h, width: w, height: h)
        }
    }

    // MARK: - Motion

    private func change(from old: ReaderModel.AskStage, to new: ReaderModel.AskStage) {
        hold?.cancel()
        let place = model.askPlace(in: size)
        switch (old, new) {
        case (_, .hidden):
            close(conversation: face != .field && face != .none)
        case (.hidden, _):
            guard let place else { return }
            let next = Self.face(new)
            let g = goal(for: next, in: place)
            var from = start(g.rect, side: place.side), round = g.corner
            // Opened from its dot: it grows out of the dot.
            if case .answer(let id) = new, let d = model.askDot(id, in: size) {
                from = CGRect(x: d.x - 7, y: d.y - 7, width: 14, height: 14)
                round = 7
            }
            var still = Transaction()
            still.disablesAnimations = true
            withTransaction(still) {
                // His last words stay in the field while it fades or turns into his question, and go only now.
                text = ""
                face = next
                frame = reduce ? g.rect : from
                corner = reduce ? g.corner : round
            }
            withAnimation(spring) { frame = g.rect; corner = g.corner }
            withAnimation(.easeOut(duration: 0.16 * Self.k)) { shown = true }
            remember(place)
        case (.thinking(let a), .answer(let b)) where a == b:
            // The answer is saved at once; the glass keeps its thinking shape a moment, then opens once.
            hold = Task { @MainActor in
                try? await Task.sleep(for: .seconds(0.4 * Self.k))
                guard !Task.isCancelled else { return }
                face = .answer(b)
                if let place = model.askPlace(in: size) { follow(goal(for: face, in: place)) }
            }
        default:
            face = Self.face(new)
            if let place { follow(goal(for: face, in: place)) }
        }
    }

    private static func face(_ s: ReaderModel.AskStage) -> Face {
        switch s {
        case .hidden: .none
        case .field: .field
        case .thinking(let id): .thinking(id)
        case .answer(let id): .answer(id)
        }
    }

    private func follow(_ g: Goal?) {
        guard let g, model.askStage != .hidden else { return }
        withAnimation(spring) { frame = g.rect; corner = g.corner }
    }

    /// Follows where the glass should be now, worked out afresh: a closure's captured goal can be a face behind.
    private func refollow() {
        let place = model.askPlace(in: size)
        remember(place)
        follow(place.map { goal(for: face, in: $0) })
    }

    private func remember(_ place: AskPlace?) {
        guard let place, model.askStage != .hidden else { return }
        towards = start(goal(for: face, in: place).rect, side: place.side)
        if case .answer(let id) = face, let d = model.askDot(id, in: size) { dot = d }
        if case .thinking(let id) = face, let d = model.askDot(id, in: size) { dot = d }
    }

    /// Put away. A conversation folds into its dot; words only selected, back towards them. After a page turn or a
    /// jump the words are gone, so it fades where it is.
    private func close(conversation: Bool) {
        hovered = nil
        let fade = { (delay: Double, length: Double) in
            withAnimation(.easeOut(duration: length * Self.k).delay(delay * Self.k)) { shown = false }
        }
        if reduce || Date.now.timeIntervalSince(turned) < 0.3 { return fade(0, 0.16) }
        if conversation, let dot {
            withAnimation(spring) { frame = CGRect(x: dot.x - 6, y: dot.y - 6, width: 12, height: 12); corner = 6 }
            fade(0.26, 0.1)
        } else {
            withAnimation(spring) { frame = towards; corner = 18 }
            fade(0, 0.16)
        }
    }

    // MARK: - The panel

    private var panel: some View {
        ZStack(alignment: .topLeading) {
            layer(face == .field) { fieldFace }
            if case .thinking(let id) = face { layer(true) { thinkingFace(id) } }
            if case .answer(let id) = face { layer(true) { answerFace(id) } }
        }
        // The glass is its frame, whatever the faces measure: the field, faded under his question, stayed its width.
        .frame(width: max(1, frame.width), height: max(1, frame.height), alignment: .topLeading)
        .background {
            // A single line of glass, the field or a question being answered, sits on the book's own lines, which read
            // through it, plainest on a dark page; it's all paper inside its rim.
            if solid {
                model.paper
            } else {
                LinearGradient(colors: isAnswer ? [model.paper.opacity(0.97), model.paper.opacity(0.7)] : [model.paper, model.paper],
                               startPoint: .top, endPoint: .bottom)
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: corner, style: .continuous))
        .glassEffect(.regular, in: RoundedRectangle(cornerRadius: corner, style: .continuous))
        .shadow(color: .black.opacity(0.12), radius: 20, y: 10)
        .animation(.easeOut(duration: (reduce ? 0.16 : 0.2) * Self.k), value: face)
    }

    private var isAnswer: Bool { if case .answer = face { true } else { false } }

    /// What the answer's pebbles stand under: the face and its last turn, answered or not.
    private var pebbleKey: String {
        guard case .answer(let id) = face, let last = model.talks[id]?.last else { return "" }
        return "\(id) \(last.id) \(last.answer.isEmpty) \(last.failed) \(model.thinking == id)"
    }

    private var busy: Bool {
        switch face {
        case .thinking(let id), .answer(let id): model.thinking == id
        case .none, .field: false
        }
    }

    /// A face of the glass: cross-fades with the others, blurring as it goes, unless motion is reduced.
    private func layer<V: View>(_ on: Bool, @ViewBuilder _ content: () -> V) -> some View {
        content()
            .opacity(on ? 1 : 0)
            .blur(radius: on || reduce ? 0 : 7)
            .allowsHitTesting(on)
            .transition(.opacity.combined(with: .modifier(active: Blurred(radius: reduce ? 0 : 7), identity: Blurred(radius: 0))))
    }

    // MARK: The field

    private var target: (words: PageSelection?, mark: Highlight?) {
        switch model.askStage {
        case .field(.words): (model.selection, nil)
        case .field(.mark(let id)): (nil, model.mark(id))
        default: (nil, nil)
        }
    }

    private var prompt: String {
        if let hovered { return hovered.name }
        let t = target
        return t.words?.figure != nil || t.mark?.figure != nil ? "Ask about this figure" : "Ask about this"
    }

    private var fieldFace: some View {
        let words = target.words, busy = model.thinking != nil
        return ZStack(alignment: .topTrailing) {
            AskField(text: $text, prompt: prompt, ghost: Self.ghost, focus: model.askFocus, onSend: send, onCancel: { model.putAwayAsk() })
                .frame(width: fieldWidth - 12 - 43)
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { typed = $0 }
                .padding(.leading, 12).padding(.top, 12.5)
                .frame(maxWidth: .infinity, alignment: .leading)
            // A saved highlight's field has no colours or ⋯: its note card has them.
            if let words {
                HStack(spacing: 0) {
                    if text.isEmpty {
                        HStack(spacing: 0) {
                            ForEach(Meaning.allCases) { m in
                                Button { model.mark(m) } label: {
                                    MeaningDot(meaning: m, size: 15)
                                        .scaleEffect(hovered == m ? 1.25 : 1)
                                        .animation(.easeOut(duration: 0.14), value: hovered)
                                        .frame(width: 25, height: 44).contentShape(Rectangle())
                                }
                                .buttonStyle(Pressed()).accessibilityLabel(m.name)
                                .onPointer { hovered = $0 ? m : (hovered == m ? nil : hovered) }
                            }
                        }
                        .transition(.opacity.combined(with: .scale(scale: 0.8, anchor: .trailing)).combined(with: .offset(x: 8)))
                    }
                    // The ⋯ goes at once when he types: its AppKit button can't fade, and would hang on as a smudge.
                    if text.isEmpty {
                        MoreMenu(model: model, text: words.text, rect: words.rect, showMe: { model.showMe(words) },
                                 later: { model.saveForLater(words) }, remove: nil, height: 44,
                                 note: { model.mark(model.lastMeaning, openNote: true) })
                            .transition(.identity)
                    } else {
                        Color.clear.frame(width: 32, height: 44).transition(.identity)
                    }
                }
                .padding(.trailing, 4)
            }
            Button(action: send) {
                Image(systemName: "arrow.up").font(.system(size: 13, weight: .bold)).foregroundStyle(.white)
                    .frame(width: 30, height: 30)
                    .background(Circle().fill(busy ? Color.secondary.opacity(0.5) : Color.coralFill))
                    .contentShape(Circle())
            }
            .buttonStyle(Pressed())
            .help(busy ? "Your last question is still being answered" : "Ask")
            .accessibilityLabel("Ask")
            .padding(.top, 7).padding(.trailing, 7)
            .opacity(text.isEmpty ? 0 : 1)
            .scaleEffect(text.isEmpty ? 0.5 : 1)
            .blur(radius: text.isEmpty ? 3 : 0)
            .allowsHitTesting(!text.isEmpty)
            .animation(.spring(duration: 0.22 * Self.k, bounce: 0), value: text.isEmpty)
        }
        .animation(.easeOut(duration: 0.16 * Self.k), value: text.isEmpty)
        .frame(width: fieldWidth, height: fieldHeight, alignment: .topLeading)
    }

    private func send() {
        let q = text
        switch model.askStage {
        case .field(.words): model.askSelected(.question, q)
        case .field(.mark): model.ask(.question, q)
        default: break
        }
    }

    // MARK: Pebbles

    /// Under an empty field, three ways to ask without typing, from least help to most. Each its own small glass,
    /// resting apart from the panel so they never run together.
    private func pebbles(_ place: AskPlace) -> some View {
        let stacked = [.right, .left].contains(place.side)
        let all: [Depth] = [.simpler, .hint, .explain]
        // In a row they wrap at the glass's width, so a narrow page takes them on two lines instead of cutting one off.
        let layout = stacked ? AnyLayout(VStackLayout(alignment: place.side == .left ? .trailing : .leading, spacing: 7))
            : AnyLayout(PebbleRows())
        return layout {
            ForEach(Array(all.enumerated()), id: \.element) { i, d in
                Button { ask(d) } label: {
                    Text(d.asked).font(.system(size: 14, weight: .medium)).foregroundStyle(.primary)
                        .padding(.horizontal, 14).frame(height: 32).contentShape(Capsule())
                }
                .buttonStyle(Pressed(scale: 0.96))
                .glassEffect(.regular.interactive(), in: .capsule)
                .clearing(model.paper)
                .transition(.asymmetric(
                    insertion: .modifier(active: PebbleIn(on: false, reduce: reduce), identity: PebbleIn(on: true, reduce: reduce))
                        .animation(.settling(0.42 * Self.k).delay(Double(i) * 0.045 * Self.k)),
                    removal: .opacity.animation(.easeOut(duration: 0.13 * Self.k))))
            }
        }
        .frame(width: stacked ? nil : max(1, size.width - 12 - frame.minX), alignment: .leading)
        .fixedSize(horizontal: stacked, vertical: true)
        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { if !stacked { fieldRow = max(32, $0) } }
        .hitFrame(hits, .pebbles)
        .frame(width: max(1, frame.width), alignment: place.side == .left ? .trailing : .leading)
        .offset(x: frame.minX, y: frame.maxY + 9)
    }

    private func ask(_ d: Depth) {
        switch model.askStage {
        case .field(.words): model.askSelected(d, d.asked)
        case .field(.mark): model.ask(d, d.asked)
        default: break
        }
    }

    // MARK: Thinking and the answer

    private func thinkingFace(_ id: UUID) -> some View {
        Text(question(id)).font(.system(size: 16)).kerning(-0.1)
            .lineLimit(1).truncationMode(.tail)
            .padding(.horizontal, 20)
            .frame(width: thinkWidth(id), height: 44, alignment: .leading)
    }

    private func answerFace(_ id: UUID) -> some View {
        let height = model.askPlace(in: size).map(answerHeight) ?? frame.height
        return AskAnswer(model: model, id: id, width: answerWidth, height: height, wider: wider, natural: $answered)
    }

    /// Under an answer, what can follow it: each its own small glass, in a row that wraps under the panel.
    private func answerPebbles(_ last: AskTurn) -> some View {
        PebbleRows {
            ForEach(Array(askPebbles(after: last).enumerated()), id: \.element) { i, p in
                Button { take(p, after: last) } label: {
                    Text(title(p, after: last)).font(.system(size: 14, weight: .medium))
                        .foregroundStyle(on(p, after: last) ? Color.coral : .primary)
                        .padding(.horizontal, 14).frame(height: 32).contentShape(Capsule())
                        .contentTransition(.opacity)
                }
                .buttonStyle(Pressed(scale: 0.96))
                .glassEffect(.regular.interactive(), in: .capsule)
                .clearing(model.paper)
                .transition(.asymmetric(
                    insertion: .modifier(active: PebbleIn(on: false, reduce: reduce), identity: PebbleIn(on: true, reduce: reduce))
                        .animation(.settling(0.42 * Self.k).delay(Double(i) * 0.045 * Self.k)),
                    removal: .opacity.animation(.easeOut(duration: 0.13 * Self.k))))
            }
        }
        .frame(width: answerWidth, alignment: .leading)
        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { row = max(32, $0) }
        .hitFrame(hits, .pebbles)
        .offset(x: frame.minX, y: frame.maxY + 9)
    }

    private func title(_ p: AskPebble, after t: AskTurn) -> String {
        switch p {
        case .explain: "Explain It"
        case .simpler: "A Simpler Case"
        case .deeper: "Go Deeper"
        case .beyond: "Beyond the Book"
        case .keep: kept(t) ? "In Your Note" : "Keep as Note"
        case .foldAway: "Fold Away"
        }
    }

    /// Beyond the Book open, or his words already in the note.
    private func on(_ p: AskPebble, after t: AskTurn) -> Bool {
        p == .beyond ? wider.contains(t.id) : p == .keep && kept(t)
    }

    private func kept(_ t: AskTurn) -> Bool { model.openMark.flatMap { model.mark($0.id) }?.note.contains(t.question) == true }

    private func take(_ p: AskPebble, after t: AskTurn) {
        switch p {
        case .explain: model.ask(.explain, Depth.explain.asked)
        case .simpler: model.ask(.simpler, Depth.simpler.asked)
        case .deeper: model.ask(.deeper, Depth.deeper.asked)
        case .beyond:
            withAnimation(.easeOut(duration: 0.2 * Self.k)) { if wider.contains(t.id) { wider.remove(t.id) } else { wider.insert(t.id) } }
        case .keep: if !kept(t) { model.keep(t.question) }
        case .foldAway: model.putAwayAsk()
        }
    }
}

private extension View {
    /// The page fades out under a pebble, as it does under the toolbar: the book's line it lands on peeked out between
    /// the pebbles and around them, half-readable beside their words. Feathered, so no edge of paper shows.
    func clearing(_ paper: Color) -> some View {
        background(Capsule().fill(paper).padding(.horizontal, -12).padding(.vertical, -4).blur(radius: 6).allowsHitTesting(false))
    }
}

/// A pebble on its way in: from a little above, smaller and soft, settling into place.
private struct PebbleIn: ViewModifier {
    let on: Bool
    let reduce: Bool
    func body(content: Content) -> some View {
        content
            .opacity(on ? 1 : 0)
            .scaleEffect(on || reduce ? 1 : 0.9)
            .offset(y: on || reduce ? 0 : -16)
            .blur(radius: on || reduce ? 0 : 5)
    }
}
