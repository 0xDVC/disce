import SwiftUI

/// The end of the day's practice: what he has kept. Locket's memories: each month a calendar where the days he
/// practised show what he recalled and open it; this book's chapters, each showing how many of its ideas he has; and
/// what became of the ideas he missed, by the help that followed.
struct KeptView: View {
    let practice: Practice
    let model: ReaderModel
    let go: (Card) -> Void

    private let calendar = Calendar.current
    /// The chapter tracks stay empty until today's square has landed, then fill one after another.
    @State private var filled = false
    /// Read once from the event log when the page comes up: nothing on it changes while it's showing.
    @State private var after: AfterHelp?
    /// The chapters' connecting cases he answered, newest first, read with `after`.
    @State private var joined: [EventLog.ConnectingCase] = []

    var body: some View {
        let days = recalled
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                Text(practice.unasked > 0 ? "Ready for more?" : practiced ? "Done for today" : "Nothing to practise yet")
                    .font(.system(size: 30, design: .serif)).tracking(-0.4)
                Text(line)
                    .font(.system(size: 13)).foregroundStyle(.secondary)
                    .padding(.top, 10)
                    .fixedSize(horizontal: false, vertical: true)
                StandingCalendar(days: halfYear(days), ink: RGB(model.settings.theme.ink(dark: model.dark)),
                                 ground: RGB(model.paper), dark: model.dark, landed: { filled = true }) { d in
                    Memories(date: d, cards: days[d] ?? [], book: model.record.id, go: go)
                }
                .padding(.top, 40)
                chapters.padding(.top, 36)
                misses.padding(.top, 40)
                together.padding(.top, 40)
            }
            .frame(maxWidth: 680, alignment: .leading)
            .padding(.horizontal, 48)
            .padding(.top, 72)
            .padding(.bottom, 32)
            .frame(maxWidth: .infinity)
        }
        .scrollBounceBehavior(.basedOnSize)
        .onAppear {
            let book = model.record.id
            after = AfterHelp(practice.answers.filter { $0.book == book }, tutored: EventLog.shared.tutored(book: book))
            joined = EventLog.shared.connectingCases(book: book).reversed()
        }
    }

    /// Whether this book has had questions: some left, or all of them flagged away.
    private var practiced: Bool {
        practice.cards.contains { $0.book == model.record.id } || practice.flaggedBooks.contains(model.record.id)
    }

    private var line: String {
        // A chapter he asked to go over with nothing to ask: say why, not when the next card is due.
        if let t = practice.trouble { return "Disce couldn\u{2019}t write more questions. \(Gateway.reason(t))" }
        if let d = practice.drill, practice.done == 0 {
            return "There are no questions on \u{201C}\(d.title)\u{201D} yet. Practice asks only about what you\u{2019}ve read."
        }
        guard practice.cards.contains(where: { $0.book == model.record.id }) else {
            // Every question he had here, he flagged: they're gone, but he has practised.
            if practice.flaggedBooks.contains(model.record.id), skimmed.isEmpty {
                return "The questions you flagged won\u{2019}t come up again. Read on, and new ideas come here to think through."
            }
            return skimmed.isEmpty ? "Practice asks only about what you\u{2019}ve read. Read on, and the ideas you pass come here to think through." : skimmed
        }
        let n = practice.answeredToday
        let did = n == 0 ? "" : "You practised \(n) idea\(n == 1 ? "" : "s") today. "
        // Said plainly, never as a score: those questions wait until the chapter has been read again.
        var seen = Set<String>()
        let titles = practice.waiting.filter { $0.book == model.record.id && seen.insert($0.title).inserted }.map { "\u{201C}\($0.title)\u{201D}" }
        let waits = titles.isEmpty ? "" : "The rest of \(ListFormatter.localizedString(byJoining: titles)) "
            + (titles.count == 1 ? "waits until you\u{2019}ve read it again. " : "wait until you\u{2019}ve read them again. ")
        let left = practice.unasked
        if left > 0 { return did + "\(left) more from what you\u{2019}ve read \(left == 1 ? "hasn\u{2019}t" : "haven\u{2019}t") come up yet. " + waits + skimmed }
        guard let next = practice.nextDue else { return did + waits + skimmed }
        return did + waits + skimmed + "The next one comes back \(next.formatted(.relative(presentation: .named)))."
    }

    /// Pages he went through faster than reading pace, said kindly, with what waits on them: a nudge back to the
    /// book, never a mark against him.
    private var skimmed: String {
        let s = practice.skimmed.filter { $0.book == model.record.id }
        guard let a = s.first, let b = s.last else { return "" }
        let one = a.page == b.page && a.section == b.section
        let span = a.page.map { p in one ? "Page \(p)" : "Pages \(p)\u{2013}\(b.page ?? p)" } ?? "Part of \u{201C}\(a.section)\u{201D}"
        let questions = s.count == 1 ? "the question on \(one ? "it" : "them") waits" : "the \(s.count) questions on \(one ? "it" : "them") wait"
        return "\(span) went by quickly, so \(questions) until you\u{2019}ve read \(one ? "it" : "them"). "
    }

    // MARK: Days

    /// Each day he practised, and the ideas he recalled on it, in the order he met them.
    private var recalled: [Date: [Card]] {
        let cards = Dictionary(practice.cards.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        var out: [Date: [Card]] = [:], seen = Set<String>()
        for a in practice.answers {
            let d = calendar.startOfDay(for: a.at)
            guard seen.insert("\(d.timeIntervalSince1970)#\(a.card)").inserted, let c = cards[a.card] else { continue }
            out[d, default: []].append(c)
        }
        return out
    }

    /// Twenty-six weeks, Monday first, ending with this week: the minutes he read each day, and what he recalled.
    private func halfYear(_ recalled: [Date: [Card]]) -> [ReadingDay] {
        let today = calendar.startOfDay(for: .now)
        let monday = calendar.date(byAdding: .day, value: -((calendar.component(.weekday, from: today) + 5) % 7), to: today)!
        let first = calendar.date(byAdding: .day, value: -7 * 25, to: monday)!
        let read = EventLog.shared.readingByDay(since: first)
        return (0..<(26 * 7)).compactMap { i in
            let d = calendar.date(byAdding: .day, value: i, to: first)!
            guard d <= today else { return nil }
            return ReadingDay(date: d, minutes: (read[d] ?? 0) / 60, ideas: recalled[d]?.count ?? 0,
                                        week: i / 7, weekday: i % 7)
        }
    }

    // MARK: Chapters

    private struct Chapter: Identifiable {
        let id: String
        var terms = 0, idea = 0, all = 0
        /// Where the chapter stood before today, so the line can grow by what today added.
        var termsBefore = 0, ideaBefore = 0
        var grew: Bool { terms != termsBefore || idea != ideaBefore }
    }

    private var rows: [Chapter] {
        // The same rungs as of this morning: today's answers left out.
        let today = calendar.startOfDay(for: .now)
        let earlier = practice.answers.filter { $0.at < today }
        let ladder = Ladder(earlier)
        var memory: [String: Memory] = [:]
        for a in earlier { memory[a.card] = FSRS.review(memory[a.card], a.rating, at: a.at) }
        var out: [Chapter] = []
        for c in practice.cards where c.book == model.record.id {
            let t = model.chapterTitle(at: c.position)
            if out.last?.id != t { out.append(Chapter(id: t)) }
            let r = practice.earned(c)
            let r0 = memory[c.id] == nil ? 0 : ladder.level(c.id, book: c.book, memory: memory[c.id], at: today)
            out[out.count - 1].all += 1
            if r >= 2 { out[out.count - 1].terms += 1 } else if r == 1 { out[out.count - 1].idea += 1 }
            if r0 >= 2 { out[out.count - 1].termsBefore += 1 } else if r0 == 1 { out[out.count - 1].ideaBefore += 1 }
        }
        return out
    }

    @ViewBuilder private var chapters: some View {
        let rows = rows
        if !rows.isEmpty {
            // The chapters today moved grow one after another, after every line has filled to yesterday.
            let grown = rows.filter(\.grew).map(\.id)
            VStack(alignment: .leading, spacing: 20) {
                // The key, as two swatches beside the section rather than a sentence under it.
                HStack(spacing: 14) {
                    swatch(.primary, "In the book\u{2019}s terms")
                    swatch(.primary.opacity(0.3), "In your own")
                }
                .font(.system(size: 11)).foregroundStyle(.secondary)
                ForEach(rows) { r in
                    let started = r.terms + r.idea > 0
                    let fill = Double(rows.firstIndex { $0.id == r.id } ?? 0) * 0.06
                    let grow = grown.firstIndex(of: r.id).map { 0.75 + Double(rows.count) * 0.06 + Double($0) * 0.12 }
                    VStack(alignment: .leading, spacing: 7) {
                        HStack(alignment: .firstTextBaseline) {
                            Text(chapterLabel(r.id)).font(.system(size: 13, weight: started ? .medium : .regular)).lineLimit(1)
                            Spacer(minLength: 12)
                            Count(before: r.termsBefore + r.ideaBefore, after: r.terms + r.idea, all: r.all,
                                  filled: filled, delay: grow)
                        }
                        Kept(terms: Double(r.terms) / Double(r.all), idea: Double(r.idea) / Double(r.all),
                             termsBefore: Double(r.termsBefore) / Double(r.all), ideaBefore: Double(r.ideaBefore) / Double(r.all),
                             filled: filled, delay: fill, grow: grow)
                    }
                    // A chapter not begun steps back, so the ones in progress lead.
                    .opacity(started ? 1 : 0.55)
                    .accessibilityElement(children: .combine)
                    .accessibilityValue("\(r.terms) in the book\u{2019}s terms, \(r.idea) in your own, of \(r.all)")
                }
            }
        }
    }

    private func swatch(_ fill: some ShapeStyle, _ name: String) -> some View {
        HStack(spacing: 5) {
            Capsule().fill(fill).frame(width: 12, height: 5)
            Text(name)
        }
    }

    // MARK: After a miss

    /// Each idea he missed, as a mark in the order he missed it, grouped by the help that followed: whether it came
    /// back to him on his own on a later day. Help that only carried him through the card shows as marks that don't.
    @ViewBuilder private var misses: some View {
        if let after, !after.misses.isEmpty {
            let names = Dictionary(practice.cards.map { ($0.id, $0.concept ?? $0.cue) }, uniquingKeysWith: { a, _ in a })
            let ways = AfterHelp.Way.allCases.filter { w in after.misses.contains { $0.way == w } }
            VStack(alignment: .leading, spacing: 20) {
                // Without a name, "You reasoned it out" doesn't say what is being counted.
                Text("After a miss").font(.system(size: 13, weight: .semibold))
                    .padding(.bottom, -8)
                HStack(spacing: 14) {
                    MissMark.key(.alone, "Back on your own")
                    MissMark.key(.missed, "Missed again")
                    MissMark.key(.waiting, "Not asked again yet")
                }
                .font(.system(size: 11)).foregroundStyle(.secondary)
                ForEach(Array(ways.enumerated()), id: \.element) { i, w in
                    let ms = after.misses.filter { $0.way == w }
                    let alone = ms.filter { $0.since == .alone }.count, asked = ms.filter { $0.since != .waiting }.count
                    VStack(alignment: .leading, spacing: 8) {
                        HStack(alignment: .firstTextBaseline) {
                            Text(w.name).font(.system(size: 13))
                            Spacer(minLength: 12)
                            if asked > 0 {
                                Text("\(alone) of \(asked)").font(.system(size: 12)).monospacedDigit().foregroundStyle(.secondary)
                            }
                        }
                        MissMarks(misses: ms, names: names, shown: filled, delay: 0.35 + Double(i) * 0.1)
                    }
                    .accessibilityElement(children: .combine)
                    .accessibilityValue("\(alone) of \(asked) came back on your own"
                                        + (ms.count > asked ? ", \(ms.count - asked) not asked again yet" : ""))
                }
            }
        }
    }

    /// Each chapter's connecting case, newest first: the two ideas it took and how his answer went, counted like
    /// After a miss. A click shows the case and what he wrote.
    @ViewBuilder private var together: some View {
        if !joined.isEmpty {
            let read = joined.filter { $0.label != nil }
            let had = read.filter { $0.label != .missing }.count
            VStack(alignment: .leading, spacing: 2) {
                HStack(alignment: .firstTextBaseline) {
                    Text("Two ideas together").font(.system(size: 13, weight: .semibold))
                    Spacer(minLength: 12)
                    if !read.isEmpty {
                        Text("\(had) of \(read.count)").font(.system(size: 12)).monospacedDigit().foregroundStyle(.secondary)
                            .accessibilityLabel("\(had) of \(read.count) had both ideas")
                    }
                }
                .padding(.bottom, 8)
                // The rows' press highlight reaches past the text, so the marks line up with the heading.
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(Array(joined.enumerated()), id: \.offset) { _, c in CaseRow(item: c) }
                }
                .padding(.horizontal, -10)
            }
        }
    }
}

/// One chapter's connecting case: a mark filled when his answer had both ideas, a ring when it didn't, faint when it
/// couldn't be read; the chapter and the two ideas; and, open, the case and what he wrote.
private struct CaseRow: View {
    let item: EventLog.ConnectingCase
    @State private var open = false

    private var result: String { item.label?.rating.name ?? "" }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button {
                withAnimation(.timingCurve(0.23, 1, 0.32, 1, duration: 0.25)) { open.toggle() }
            } label: {
                HStack(alignment: .firstTextBaseline, spacing: 12) {
                    MissMark(since: item.label.map { $0 == .missing ? .missed : .alone } ?? .waiting)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(chapterLabel(item.title)).font(.system(size: 13)).lineLimit(1)
                        if !item.names.isEmpty {
                            Text(item.names.joined(separator: " and ")).font(.system(size: 12)).foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                    }
                    Spacer(minLength: 12)
                    Text(result).font(.system(size: 12)).foregroundStyle(.secondary)
                    Image(systemName: "chevron.right")
                        .font(.system(size: 10, weight: .semibold)).foregroundStyle(.tertiary)
                        .rotationEffect(.degrees(open ? 90 : 0))
                }
                .padding(.horizontal, 10).padding(.vertical, 8)
                .contentShape(Rectangle())
            }
            .buttonStyle(PressRow())
            .focusEffectDisabled()
            .accessibilityValue(result)
            .accessibilityHint(open ? "Hides the case" : "Shows the case and your answer")
            if open {
                VStack(alignment: .leading, spacing: 12) {
                    Text(item.question)
                        .font(.system(size: 15, design: .serif)).lineSpacing(2)
                        .fixedSize(horizontal: false, vertical: true)
                    if !item.answer.isEmpty {
                        HStack(alignment: .top, spacing: 12) {
                            RoundedRectangle(cornerRadius: 1.5).fill(.quaternary).frame(width: 3)
                            Text(item.answer).font(.system(size: 13)).foregroundStyle(.secondary).lineSpacing(2)
                                .textSelection(.enabled)
                        }
                        .fixedSize(horizontal: false, vertical: true)
                    }
                    if item.label == .missing, !item.missing.isEmpty {
                        Text("Missing: \(item.missing)").font(.system(size: 12)).foregroundStyle(.secondary)
                    }
                }
                // Under the chapter's name, past the mark.
                .padding(.leading, 10 + MissMark.size + 12).padding(.trailing, 10).padding(.top, 2).padding(.bottom, 12)
                // Closing, it fades before the row below has come up through it.
                .transition(.asymmetric(insertion: .opacity.combined(with: .offset(y: -4)),
                                        removal: .opacity.animation(.easeOut(duration: 0.1))))
            }
        }
        // A closing case shrinks away inside its own row, as a Mac disclosure does, never over the next one.
        .clipped()
    }
}

private extension AfterHelp.Way {
    var name: String {
        switch self {
        case .reasoned: "You reasoned it out"
        case .explained: "The tutor explained it"
        case .read: "You read the book\u{2019}s words"
        case .skipped: "No tutor, by chance"
        }
    }
}

/// One missed idea: filled once it came back to him on his own, a ring when he missed it again, faint until asked.
private struct MissMark: View {
    let since: AfterHelp.Since
    static let size = 8.0

    var body: some View {
        switch since {
        case .alone: Circle().fill(.primary).frame(width: Self.size, height: Self.size)
        case .missed: Circle().strokeBorder(.primary, lineWidth: 1.5).frame(width: Self.size, height: Self.size)
        case .waiting: Circle().fill(.quaternary).frame(width: Self.size, height: Self.size)
        }
    }

    static func key(_ since: AfterHelp.Since, _ name: String) -> some View {
        HStack(spacing: 5) {
            MissMark(since: since)
            Text(name)
        }
    }
}

/// A row of missed ideas, oldest first. They come in one after another once the page has settled, each with a
/// little give; hovering one names the idea.
private struct MissMarks: View {
    let misses: [AfterHelp.Miss]
    let names: [String: String]
    let shown: Bool
    let delay: Double
    /// As many as fit across the page; the count beside the row covers them all.
    static let most = 44
    @State private var on = false
    @Environment(\.accessibilityReduceMotion) private var reduce

    var body: some View {
        HStack(spacing: 5) {
            ForEach(Array(misses.suffix(Self.most).enumerated()), id: \.element.id) { i, m in
                MissMark(since: m.since)
                    .scaleEffect(on || reduce ? 1 : 0.4)
                    .opacity(on ? 1 : 0)
                    .animation(reduce ? .easeOut(duration: 0.2) : .spring(duration: 0.4, bounce: 0.3).delay(delay + Double(i) * 0.02),
                               value: on)
                    .help(names[m.card].map { "\($0) \u{00B7} missed \(m.at.formatted(.dateTime.month(.abbreviated).day()))" } ?? "")
            }
        }
        .frame(height: MissMark.size)
        .onChange(of: shown, initial: true) { if shown { on = true } }
    }
}

/// One chapter's ideas as a thin track: the book's words in ink, his own in a lighter ink, the rest empty.
private struct Kept: View {
    let terms: Double
    let idea: Double
    var termsBefore: Double? = nil
    var ideaBefore: Double? = nil
    var filled = true
    var delay = 0.0
    /// When today moved this chapter: how long after the fill its line grows from yesterday's length to today's.
    var grow: Double? = nil
    @State private var shown = 0.0
    @State private var today = false
    @Environment(\.accessibilityReduceMotion) private var reduce

    var body: some View {
        let t = today ? terms : termsBefore ?? terms, i = today ? idea : ideaBefore ?? idea
        GeometryReader { g in
            HStack(spacing: 0) {
                Rectangle().fill(.primary).frame(width: g.size.width * t)
                Rectangle().fill(.primary.opacity(0.3)).frame(width: g.size.width * i)
                Spacer(minLength: 0)
            }
            // Fills from the left as one piece, scaled rather than resized so nothing relays out.
            .scaleEffect(x: shown, anchor: .leading)
        }
        .onChange(of: filled, initial: true) {
            guard filled else { return }
            guard !reduce else { withAnimation(.easeOut(duration: 0.2)) { shown = 1; today = true }; return }
            withAnimation(.timingCurve(0.23, 1, 0.32, 1, duration: 0.7).delay(delay)) { shown = 1 }
            // Then today's gain pushes on from where yesterday stopped, with a little give at the end.
            guard let grow else { today = true; return }
            withAnimation(.spring(duration: 0.55, bounce: 0.18).delay(grow)) { today = true }
        }
        .frame(height: 5)
        .background(.quaternary)
        .clipShape(Capsule())
    }
}

/// A chapter's \u{201C}n of m\u{201D}: yesterday's n until its line grows, then the digits today changed roll.
private struct Count: View {
    let before: Int
    let after: Int
    let all: Int
    let filled: Bool
    let delay: Double?
    @State private var now: Int?

    var body: some View {
        Text("\(now ?? before) of \(all)")
            .font(.system(size: 12)).monospacedDigit()
            .foregroundStyle(now != nil && after != before ? .primary : .secondary)
            .contentTransition(.numericText(value: Double(now ?? before)))
            .onChange(of: filled, initial: true) {
                guard filled, now == nil else { return }
                guard let delay else { now = after; return }
                withAnimation(.spring(duration: 0.45, bounce: 0.1).delay(delay + 0.05)) { now = after }
            }
    }
}
