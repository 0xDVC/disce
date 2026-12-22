import SwiftUI

/// What he saved while reading, over the page once a section is done: one of them for ten minutes, or read on.
struct RabbitHoleSpace: View {
    let model: ReaderModel
    @State private var leaving = false
    /// The one he is looking into, and when its time is up.
    @State private var into: UUID?
    @State private var until = Date.distantFuture
    @State private var over = false
    /// The time ran out on a question he was typing, which he can still ask.
    @State private var last = false
    /// He is writing what he found, not asking.
    @State private var finding = false
    @State private var text = ""
    @FocusState private var typing: Bool

    private static let fieldID = "field"
    private var hole: RabbitHole? { model.holes.first { $0.id == into } }
    private var busy: Bool { hole?.turns.last.map { $0.answer.isEmpty && !$0.failed } ?? false }
    private var answered: Bool { hole?.turns.contains { !$0.answer.isEmpty } == true }
    private var written: String { text.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var back: String { model.pageLabel.map { "Back to Page \($0)" } ?? "Back to the Book" }

    var body: some View {
        Takeover(background: model.paper, dark: model.dark, leaving: leaving,
                 recede: { model.receded = $0 }, gone: { model.closeHoles() }) { risen in
            VStack(spacing: 0) {
                ScrollViewReader { proxy in
                    ScrollView {
                        Group { if let hole { dig(hole) } else { list } }
                            .frame(maxWidth: 560, alignment: .leading)
                            .padding(.horizontal, 48).padding(.top, 96).padding(.bottom, 24)
                            .frame(maxWidth: .infinity)
                    }
                    .scrollBounceBehavior(.basedOnSize)
                    // What scrolls up fades out before it reaches the time left.
                    .mask {
                        VStack(spacing: 0) {
                            if into != nil {
                                Color.clear.frame(height: 40)
                                LinearGradient(colors: [.clear, .black], startPoint: .top, endPoint: .bottom).frame(height: 28)
                            }
                            Color.black
                        }
                    }
                    .onChange(of: hole?.turns) {
                        guard let last = hole?.turns.last?.id else { return }
                        DispatchQueue.main.async { withAnimation(.spring(duration: 0.4, bounce: 0)) { proxy.scrollTo(last, anchor: .top) } }
                    }
                    // The field he writes in stays in view, as it comes up and as it grows.
                    .onChange(of: finding) { _, on in
                        if on { DispatchQueue.main.async { withAnimation(.spring(duration: 0.4, bounce: 0)) { proxy.scrollTo(Self.fieldID, anchor: .bottom) } } }
                    }
                    .onChange(of: text) { if !written.isEmpty { proxy.scrollTo(Self.fieldID, anchor: .bottom) } }
                }
                controls.padding(.top, 6).padding(.bottom, 28).rises(risen)
            }
            .overlay(alignment: .top) { if into != nil { clock.padding(.top, 16) } }
        }
        // The field went while the answer was coming; back, it takes what he types next.
        .onChange(of: busy) { _, busy in
            guard !busy else { return }
            if over { withAnimation(.easeOut(duration: 0.2)) { finding = answered } }
            focus()
        }
        .background { Button("Back to the Book", action: leave).keyboardShortcut(.cancelAction).opacity(0) }
        .task(id: into) {
            guard into != nil else { return }
            try? await Task.sleep(for: .seconds(max(0, until.timeIntervalSinceNow)))
            guard !Task.isCancelled else { return }
            // Time's up: no more questions, only what he found. One he is typing is still asked, so his question never
            // turns into the note under his hands.
            withAnimation(.easeOut(duration: 0.2)) {
                over = true
                last = !finding && !written.isEmpty
                if !last { finding = answered }
            }
        }
    }

    // MARK: What he saved

    private var list: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("You finished \(model.holesTitle)").font(.system(size: 24, weight: .medium, design: .serif))
            Text(model.holes.count == 1 ? "One thing caught your eye. Look into it, or read on."
                                        : "\(model.holes.count) things caught your eye. Look into one, or read on.")
                .font(.system(size: 13)).foregroundStyle(.secondary).padding(.top, 6)
            VStack(spacing: 0) {
                ForEach(model.holes) { h in
                    Divider()
                    HStack(spacing: 14) {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(h.question ?? "\u{201C}\(short(h))\u{201D}")
                                .font(.system(size: 16, design: .serif)).fixedSize(horizontal: false, vertical: true)
                            Text(place(h)).font(.system(size: 12)).foregroundStyle(.secondary).lineLimit(1)
                        }
                        Spacer(minLength: 0)
                        Button("\(RabbitHole.minutes) Minutes") { start(h) }.buttonStyle(.glass).buttonBorderShape(.capsule)
                        Button { withAnimation(.easeOut(duration: 0.2)) { model.forget(h.id) } } label: {
                            Image(systemName: "xmark").font(.system(size: 11, weight: .semibold)).foregroundStyle(.tertiary)
                                .frame(width: 24, height: 24).contentShape(Rectangle())
                        }
                        .buttonStyle(.plain).help("Let It Go").accessibilityLabel("Let It Go")
                    }
                    .padding(.vertical, 14)
                }
            }
            .padding(.top, 22)
        }
        // The last one let go: there is nothing left here.
        .onChange(of: model.holes.isEmpty) { _, none in if none { leave() } }
    }

    /// His words, cut after a whole one when they run long.
    private func short(_ h: RabbitHole) -> String {
        guard h.at.text.count > 140 else { return h.at.text }
        let cut = h.at.text.prefix(140)
        return (cut.lastIndex(of: " ").map { cut[..<$0] } ?? cut) + "\u{2026}"
    }

    private func place(_ h: RabbitHole) -> String {
        let page = model.page(of: h.at).map { "Page \($0)" }
        return h.question == nil ? page ?? "" : [page, "\u{201C}\(h.at.text)\u{201D}"].compactMap { $0 }.joined(separator: " \u{00B7} ")
    }

    // MARK: One of them

    private func dig(_ h: RabbitHole) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(h.question ?? "What lies behind \u{201C}\(short(h))\u{201D}?")
                .font(.system(size: 24, weight: .medium, design: .serif)).fixedSize(horizontal: false, vertical: true)
            if h.question != nil { Text(place(h)).font(.system(size: 13)).foregroundStyle(.secondary).lineLimit(1).padding(.top, 6) }
            ForEach(h.turns) { t in
                VStack(alignment: .leading, spacing: 10) {
                    Text(t.question).font(.system(size: 14)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    if t.failed {
                        HStack(spacing: 8) {
                            Text(t.why ?? "Couldn\u{2019}t look into it just now.").foregroundStyle(.secondary)
                            if t.why != nil { SettingsButton { Text("Settings") }.buttonStyle(.coralLink) }
                            else if t.id == h.turns.last?.id, !over { Button("Try Again") { model.look(into: h.id, t.question) }.buttonStyle(.coralLink) }
                        }
                        .font(.system(size: 13))
                    } else if t.answer.isEmpty {
                        ProgressView().controlSize(.small)
                    } else {
                        Text(t.answer).font(.system(size: 16, design: .serif)).lineSpacing(4)
                            .textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                        Text("General knowledge, not from this book").font(.system(size: 11)).foregroundStyle(.tertiary)
                    }
                }
                .padding(.top, 24).id(t.id)
                .transition(.opacity.combined(with: .offset(y: 6)))
            }
            if !busy, !over || finding || last { field(h).padding(.top, 28).padding(.bottom, 12).id(Self.fieldID) }
        }
    }

    private func field(_ h: RabbitHole) -> some View {
        let first = !h.turns.contains { !$0.answer.isEmpty }
        return VStack(alignment: .leading, spacing: 10) {
            if finding { Text("What did you find, in a line or two?").font(.system(size: 14, weight: .medium)) }
            else if first { Text("Before looking, what\u{2019}s your guess?").font(.system(size: 14, weight: .medium)) }
            HStack(alignment: .top, spacing: 12) {
                RoundedRectangle(cornerRadius: 1.5).fill(.quaternary).frame(width: 3)
                TextField(finding || first ? "In your own words" : "Ask one more thing", text: $text, axis: .vertical)
                    .textFieldStyle(.plain).font(.system(size: 15)).lineLimit(1...6)
                    .focused($typing)
                    .onSubmit(send)
            }
            .fixedSize(horizontal: false, vertical: true)
        }
    }

    /// Whole minutes, not seconds: a running clock is one more thing to watch.
    private var clock: some View {
        TimelineView(.periodic(from: .now, by: 5)) { t in
            let left = Int((until.timeIntervalSince(t.date) / 60).rounded(.up))
            Text(over ? "That\u{2019}s \(RabbitHole.minutes) minutes" : left <= 1 ? "Last minute" : "\(left) minutes left")
        }
        .font(.system(size: 13, weight: .semibold)).foregroundStyle(.tertiary).monospacedDigit()
        .allowsHitTesting(false)
    }

    // MARK: Controls

    private var controls: some View {
        GlassEffectContainer(spacing: 10) {
            HStack(spacing: 10) {
                if into == nil {
                    primary("Read On", leave)
                } else if finding, !written.isEmpty {
                    Button(action: leave) { Text(back).frame(minWidth: 72) }.buttonStyle(.glass)
                    primary("Save", keep)
                } else {
                    if !finding, answered, !busy {
                        Button {
                            withAnimation(.easeOut(duration: 0.2)) { finding = true }
                            focus()
                        } label: { Text("Save What I Found").frame(minWidth: 72) }.buttonStyle(.glass)
                    }
                    primary(back, leave)
                }
            }
        }
        .controlSize(.large)
        .buttonBorderShape(.capsule)
    }

    private func primary(_ title: String, _ run: @escaping () -> Void) -> some View {
        Button(action: run) { Text(title).frame(minWidth: 120).foregroundStyle(.white) }
            .buttonStyle(.glassProminent).tint(.coralFill)
            .keyboardShortcut(.return, modifiers: .command)
    }

    private func start(_ h: RabbitHole) {
        until = .now + Double(RabbitHole.minutes) * 60
        (over, last, finding, text) = (false, false, false, "")
        withAnimation(.easeOut(duration: 0.2)) { into = h.id }
        focus()
    }

    private func send() {
        guard let hole, !written.isEmpty, !busy else { return }
        if finding { return keep() }
        last = false
        model.look(into: hole.id, written)
        text = ""
    }

    private func keep() {
        guard let hole, !written.isEmpty else { return }
        model.keepFound(hole.id, written)
        Sound.place.play()
        text = ""
        guard !model.holes.isEmpty else { return leave() }
        withAnimation(.easeOut(duration: 0.2)) { into = nil }
    }

    /// Once the field is on screen; set in the same update, focus is lost with the view it replaces.
    private func focus() { Task { try? await Task.sleep(for: .milliseconds(170)); typing = true } }

    private func leave() {
        guard !leaving else { return }
        typing = false
        leaving = true
    }
}
