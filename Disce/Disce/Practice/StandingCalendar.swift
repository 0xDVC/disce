import SwiftUI

/// Bencho's Standing calendar (bencho.dev), drawn with Disce's days: half a year as a code host draws commits, a
/// column per week and a square per day, further along the icon's gradient the longer he read. Switch to Skyline and
/// it stands up: the camera tips back and turns while every day rises into a bar as tall as its minutes, a wave
/// running from the first week to the last. Point at a day for its date and what he did; while it stands, drag to turn
/// it. Click a day he practised to see what he recalled.
/// A day in the standing calendar: the minutes he read, and how many ideas he recalled.
struct ReadingDay {
    let date: Date
    let minutes: Double
    let ideas: Int
    let week: Int
    let weekday: Int
}

struct StandingCalendar<Detail: View>: View {
    let days: [ReadingDay]
    let ink: RGB
    let ground: RGB
    let dark: Bool
    /// What a day he recalled something on opens to.
    /// Called once today's square has landed, so the rest of the page can follow it.
    var landed: () -> Void = {}
    @ViewBuilder let detail: (Date) -> Detail
    /// Until today lands, the figures show the half year as it stood before today; then the digits today changed roll.
    @State private var counted = false

    private struct Chosen: Identifiable {
        let id: Date
        let at: CGRect
    }
    @State private var chosen: Chosen?

    /// It arrives standing and lies down into the flat calendar, so the switch is shown once before it is needed.
    @State private var standing = true
    /// Today's bar rising out of the floor in the skyline, last of all: 0 flat, 1 at its full height.
    @State private var grow = 0.0
    /// Today's square on each axis: 1 in place, 0 gone. The two settle a beat apart, which is what makes it jelly.
    @State private var popX = 1.0
    @State private var popY = 1.0
    @State private var turn = 0.0
    @State private var held: Double?
    @State private var hover: Int?
    @State private var point = CGPoint.zero
    @Environment(\.accessibilityReduceMotion) private var reduce

    @State private var width = 560.0
    @State private var near = false
    /// The flat calendar is 26 weeks by 7 days plus the month names; its height follows the column's width so the
    /// squares fill it, and the standing skyline fits the same frame by pulling the camera back.
    private var height: Double { (width * 0.32).rounded() }

    var body: some View {
        let stats = Stats(counted ? days : Array(days.dropLast()) + days.suffix(1).map {
            ReadingDay(date: $0.date, minutes: 0, ideas: 0, week: $0.week, weekday: $0.weekday)
        })
        VStack(alignment: .leading, spacing: 20) {
            // The half year in four figures, the number first: it is what the eye looks for.
            HStack(alignment: .lastTextBaseline, spacing: 0) {
                figure(stats.hours, "Hours read")
                figure("\(stats.active)", "Active days")
                figure("\(stats.best) min", "Best day")
                figure("\(stats.streak) day\(stats.streak == 1 ? "" : "s")", "Streak")
                Spacer(minLength: 12)
                switcher
                    // Chrome that stays out of the way until the pointer comes to the picture, as the reader's does.
                    .opacity(near || standing ? 1 : 0)
                    .animation(.easeOut(duration: 0.18), value: near)
            }
            Skyline(days: days, t: standing ? 1 : 0, turn: standing ? turn : 0, grow: grow, popX: popX, popY: popY, hover: hover, ink: ink, ground: ground, dark: dark)
                // Critically damped: a tap carries no momentum, so the bars rise and settle without overshooting.
                .animation(reduce ? .easeOut(duration: 0.2) : .spring(response: 0.5, dampingFraction: 0.86), value: standing)
                .animation(held == nil ? .spring(response: 0.4, dampingFraction: 1) : nil, value: turn)
                .frame(maxWidth: .infinity)
                .frame(height: height)
                .onGeometryChange(for: Double.self) { $0.size.width } action: { width = $0 }
                .contentShape(Rectangle())
                .onContinuousHover { phase in
                    switch phase {
                    case .active(let p):
                        point = p
                        hover = held == nil ? pick(p) : nil
                    case .ended: hover = nil
                    }
                }
                .gesture(DragGesture(minimumDistance: 4).onChanged { g in
                    guard standing else { return }
                    if held == nil { held = turn }
                    turn = max(-40, min(40, held! + g.translation.width * 0.35))
                }.onEnded { _ in held = nil })
                .onTapGesture { p in
                    guard let i = pick(p), days[i].ideas > 0 else { return }
                    Sound.tock.play()
                    chosen = Chosen(id: days[i].date, at: CGRect(x: p.x - 6, y: p.y - 6, width: 12, height: 12))
                }
                .popover(item: $chosen, attachmentAnchor: .rect(.rect(chosen?.at ?? .zero)), arrowEdge: .bottom) { c in
                    detail(c.id)
                }
                .overlay(alignment: .topLeading) { tip }
                .accessibilityElement()
                .accessibilityLabel("Half a year of reading, \(standing ? "standing as bars" : "as a calendar")")
        }
        .onHover { near = $0 }
        .onChange(of: standing) { if !standing { turn = 0 } }
        .onAppear { if reduce { standing = false } }
        .task { await arrive() }
    }

    /// The half year stands; today, the last bar, rises out of the floor as tall as today's reading, taking longer the
    /// more there is to raise. Then the calendar lies down with today gone from it, and once it lands today's square
    /// jelly-pops back into its place.
    private func arrive() async {
        guard !reduce else {
            grow = 1
            withAnimation(.easeOut(duration: 0.2)) { counted = true }
            landed()
            return
        }
        let weight = min(days.last?.minutes ?? 0, 90) / 90
        popX = 1; popY = 1
        try? await Task.sleep(for: .milliseconds(300))
        withAnimation(.spring(response: 0.45 + 0.35 * weight, dampingFraction: 0.8)) { grow = 1 }
        try? await Task.sleep(for: .milliseconds(Int(550 + 350 * weight)))
        // Today drops out quickly as the rest lies down, so its return reads as an arrival.
        withAnimation(.easeIn(duration: 0.14)) { popX = 0; popY = 0 }
        standing = false
        try? await Task.sleep(for: .milliseconds(620))
        Sound.pop.play()
        // Wide first, then tall: two loose springs started a beat apart squash and stretch the square as it settles.
        withAnimation(.spring(response: 0.5, dampingFraction: 0.38)) { popX = 1 }
        try? await Task.sleep(for: .milliseconds(55))
        withAnimation(.spring(response: 0.46, dampingFraction: 0.42)) { popY = 1 }
        // As it lands, only the digits today changed roll over, the streak's ticking up most of all.
        try? await Task.sleep(for: .milliseconds(120))
        withAnimation(.spring(response: 0.45, dampingFraction: 1)) { counted = true }
        landed()
    }

    /// Flat or standing: two glyphs in one glass capsule, the chosen one on a soft ink disc.
    private var switcher: some View {
        HStack(spacing: 2) {
            ForEach([false, true], id: \.self) { up in
                Button { standing = up } label: {
                    Image(systemName: up ? "chart.bar.fill" : "square.grid.3x3.fill")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(standing == up ? AnyShapeStyle(.primary) : AnyShapeStyle(.tertiary))
                        .frame(width: 30, height: 24)
                        .background(Capsule().fill(.primary.opacity(standing == up ? 0.1 : 0)))
                        .contentShape(Capsule())
                }
                .buttonStyle(Press())
                .help(up ? "Skyline" : "Calendar")
                .accessibilityLabel(up ? "Skyline" : "Calendar")
                .accessibilityAddTraits(standing == up ? .isSelected : [])
            }
        }
        .padding(3)
        .glassEffect(.regular, in: .capsule)
        .animation(.spring(response: 0.3, dampingFraction: 1), value: standing)
    }

    private func pick(_ p: CGPoint) -> Int? {
        Skyline.layout(days, t: standing ? 1 : 0, turn: standing ? turn : 0, size: CGSize(width: width, height: height))
            .faces.last { $0.path.contains(p) }?.day
    }

    @ViewBuilder private var tip: some View {
        if let i = hover {
            let d = days[i]
            VStack(alignment: .leading, spacing: 1) {
                Text(d.minutes < 1 && d.ideas == 0 ? "Nothing" : [
                    d.minutes >= 1 ? "\(Int(d.minutes.rounded())) min read" : nil,
                    d.ideas > 0 ? "\(d.ideas) recalled" : nil,
                ].compactMap { $0 }.joined(separator: " \u{00B7} "))
                    .font(.system(size: 12, weight: .semibold))
                Text(d.date.formatted(.dateTime.weekday(.wide).month(.abbreviated).day()))
                    .font(.system(size: 11)).foregroundStyle(.secondary)
            }
            .padding(.horizontal, 10).padding(.vertical, 6)
            .glassEffect(.regular, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .fixedSize()
            .offset(x: min(point.x + 14, width - 140), y: max(point.y - 54, -10))
            .allowsHitTesting(false)
        }
    }

    private func figure(_ value: String, _ name: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(value).font(.system(size: 22, weight: .semibold)).tracking(-0.4).monospacedDigit()
                .contentTransition(.numericText())
            Text(name).font(.system(size: 11)).foregroundStyle(.secondary)
        }
        .frame(minWidth: 96, alignment: .leading)
        .padding(.trailing, 20)
        .accessibilityElement(children: .combine)
    }

    /// Gives a little on pointer-down, before the click lands.
    private struct Press: ButtonStyle {
        func makeBody(configuration: Configuration) -> some View {
            configuration.label
                .scaleEffect(configuration.isPressed ? 0.92 : 1)
                .animation(.easeOut(duration: 0.1), value: configuration.isPressed)
        }
    }

    private struct Stats {
        var hours = "0", active = 0, best = 0, streak = 0
        init(_ days: [ReadingDay]) {
            let total = days.reduce(0) { $0 + $1.minutes }
            hours = total / 60 < 10 ? (total / 60).formatted(.number.precision(.fractionLength(1))) : "\(Int(total / 60))"
            var run = 0
            for d in days {
                let did = d.minutes >= 1 || d.ideas > 0
                if did { active += 1 }
                best = max(best, Int(d.minutes.rounded()))
                run = did ? run + 1 : 0
                streak = max(streak, run)
            }
        }
    }
}

struct RGB {
    var r, g, b: Double
    init(_ r: Double, _ g: Double, _ b: Double) { self.r = r; self.g = g; self.b = b }
    init(hex: UInt32) { self.init(Double(hex >> 16 & 0xFF) / 255, Double(hex >> 8 & 0xFF) / 255, Double(hex & 0xFF) / 255) }
    init(_ c: Color) {
        let n = NSColor(c).usingColorSpace(.sRGB) ?? .white
        self.init(n.redComponent, n.greenComponent, n.blueComponent)
    }
    func mix(_ o: RGB, _ k: Double) -> RGB { RGB(r + (o.r - r) * k, g + (o.g - g) * k, b + (o.b - b) * k) }
    var color: Color { Color(red: r, green: g, blue: b) }
}

/// The picture: every day a box, painted far to near. `t` runs 0 (the flat calendar from straight above) to 1 (the
/// skyline from well above, turned); the tilt, the turn and every bar's height are read off it, so they cannot fall
/// out of step. Sprung from outside, so the bars land a touch past their height and settle.
private struct Skyline: View, Animatable {
    let days: [ReadingDay]
    var t: Double
    var turn: Double
    var grow: Double
    var popX: Double
    var popY: Double
    let hover: Int?
    let ink: RGB
    let ground: RGB
    let dark: Bool

    var animatableData: AnimatablePair<AnimatablePair<Double, Double>, AnimatablePair<Double, AnimatablePair<Double, Double>>> {
        get { AnimatablePair(AnimatablePair(t, turn), AnimatablePair(grow, AnimatablePair(popX, popY))) }
        set {
            t = newValue.first.first; turn = newValue.first.second
            grow = newValue.second.first; popX = newValue.second.second.first; popY = newValue.second.second.second
        }
    }

    static let weeks = 26, cell = 12.0, gap = 4.0, cap = 90.0
    static var step: Double { cell + gap }
    /// The five steps of the key in minutes: none, then less to more.
    static func level(_ d: ReadingDay) -> Int {
        let m = d.minutes
        return m < 1 ? (d.ideas > 0 ? 1 : 0) : m < 10 ? 1 : m < 25 ? 2 : m < 45 ? 3 : 4
    }
    /// Each step's colour: an empty day a breath of ink on the page, then the icon's gradient (AppIcon's delta), peach
    /// to coral and on toward plum. The more he read, the further a day stands from the page: darker on a light page,
    /// brighter on a dark one, so there it runs the other way. The last step stops short of plum, at a wine: plum
    /// itself reads as a different mark, not as more.
    static func ramp(ink: RGB, ground: RGB, dark: Bool) -> [RGB] {
        let peach = RGB(hex: dark ? 0xFFC9B5 : 0xF59B80), coral = RGB(hex: dark ? 0xF28E78 : 0xDA5F4C)
        let wine = coral.mix(RGB(hex: dark ? 0xA45A82 : 0x6A2D58), 0.6)
        let steps = dark ? [wine, coral, peach] : [peach, coral, wine]
        return [ground.mix(ink, 0.08), ground.mix(steps[0], 0.5)] + steps
    }

    struct Face {
        let path: Path
        let day: Int
        let depth: Double
        let kind: Int  // 0 top, 1 front, 2 end
    }

    static func layout(_ days: [ReadingDay], t: Double, turn: Double, grow: Double = 1, size: CGSize)
        -> (faces: [Face], months: [(String, CGPoint)]) {
        let ts = max(0, min(1.08, t))
        // From straight above, tipped back and turned a little, so each day stands apart from the one behind it.
        let pitch = (90 - 40 * ts) * .pi / 180
        let yaw = (-20 * min(1, ts) + turn) * .pi / 180
        let sy = sin(yaw), cy = cos(yaw), sp = sin(pitch), cp = cos(pitch)
        let ox = Double(weeks) * step / 2, oy = 7 * step / 2
        func proj(_ x: Double, _ y: Double, _ z: Double) -> (CGPoint, Double) {
            let X = x - ox, Y = y - oy
            let rx = X * cy - Y * sy, ry = X * sy + Y * cy
            return (CGPoint(x: rx, y: ry * sp - z * cp), ry * cp + z * sp)
        }
        // Gentle, not a tower: the longest day stands about three squares tall.
        let tall = 0.72 * 64, spread = 0.3
        var raw: [(pts: [CGPoint], day: Int, depth: Double, kind: Int)] = []
        for (i, d) in days.enumerated() {
            let lag = Double(d.week) / Double(weeks - 1) * spread
            let rise = max(0, min(1.15, (t - lag) / (1 - spread)))
            let z = (d.minutes >= 1 || d.ideas > 0 ? max(2, min(d.minutes, cap) / cap * tall) * rise : 0.6 * rise)
                * (i == days.count - 1 ? grow : 1)
            let x0 = Double(d.week) * step, y0 = Double(d.weekday) * step, x1 = x0 + cell, y1 = y0 + cell
            let depth = proj((x0 + x1) / 2, (y0 + y1) / 2, z / 2).1
            if z > 0.4 {
                raw.append(([proj(x0, y1, z).0, proj(x1, y1, z).0, proj(x1, y1, 0).0, proj(x0, y1, 0).0], i, depth - 0.01, 1))
                if abs(sy) > 0.06 {
                    let e = sy < 0 ? x0 : x1
                    raw.append(([proj(e, y0, z).0, proj(e, y1, z).0, proj(e, y1, 0).0, proj(e, y0, 0).0], i, depth - 0.02, 2))
                }
            }
            raw.append(([proj(x0, y0, z).0, proj(x1, y0, z).0, proj(x1, y1, z).0, proj(x0, y1, z).0], i, depth, 0))
        }
        raw.sort { $0.depth < $1.depth }
        // The month names ride the near edge, under the last row, so standing bars never bury them.
        var months: [(String, CGPoint)] = []
        var last = -1
        for d in days where d.weekday == 0 {
            let m = Calendar.current.component(.month, from: d.date)
            if m != last { last = m; months.append((d.date.formatted(.dateTime.month(.abbreviated)), proj(Double(d.week) * step, 7 * step + 16, 0).0)) }
        }
        // Fit: centre what is drawn, and shrink it if it would spill, leaving room for today's ring at the edge.
        let all = raw.flatMap(\.pts) + months.map(\.1)
        let minX = all.map(\.x).min() ?? 0, maxX = all.map(\.x).max() ?? 1
        let minY = all.map(\.y).min() ?? 0, maxY = all.map(\.y).max() ?? 1
        let s = min((size.width - 10) / (maxX - minX), (size.height - 10) / (maxY - minY))
        let dx = size.width / 2 - (minX + maxX) / 2 * s, dy = size.height / 2 - (minY + maxY) / 2 * s
        let place = { (p: CGPoint) in CGPoint(x: dx + p.x * s, y: dy + p.y * s) }
        // The flat calendar's rounded squares sharpen into boxes as it stands, so the bars stay crisp.
        let round = cell * 0.3 * s * max(0, 1 - min(1, ts) * 1.6)
        let faces = raw.map { f in
            Face(path: f.kind == 0 && round > 0.2 ? rounded(f.pts.map(place), round) : Path { $0.addLines(f.pts.map(place)); $0.closeSubpath() },
                 day: f.day, depth: f.depth, kind: f.kind)
        }
        return (faces, months.map { ($0.0, place($0.1)) })
    }

    /// A polygon with its corners rounded by r, or as near r as each corner's two edges allow.
    static func rounded(_ q: [CGPoint], _ r: Double) -> Path {
        Path { p in
            let n = q.count
            func mid(_ a: CGPoint, _ b: CGPoint) -> CGPoint { CGPoint(x: (a.x + b.x) / 2, y: (a.y + b.y) / 2) }
            p.move(to: mid(q[n - 1], q[0]))
            for k in 0..<n {
                let a = q[k], b = q[(k + 1) % n], prev = q[(k + n - 1) % n]
                let lim = min(hypot(a.x - prev.x, a.y - prev.y), hypot(b.x - a.x, b.y - a.y)) / 2
                p.addArc(tangent1End: a, tangent2End: b, radius: min(r, lim))
            }
            p.closeSubpath()
        }
    }

    var body: some View {
        Canvas { ctx, size in
            let (faces, months) = Self.layout(days, t: t, turn: turn, grow: grow, size: size)
            let black = RGB(0, 0, 0)
            let ramp = Self.ramp(ink: ink, ground: ground, dark: dark)
            let today = days.count - 1
            let centre = faces.first { $0.day == today && $0.kind == 0 }
                .map { CGPoint(x: $0.path.boundingRect.midX, y: $0.path.boundingRect.midY) } ?? .zero
            for f in faces {
                let level = Self.level(days[f.day]), top = ramp[level]
                // The day under the pointer goes halfway to the next step, so it stays in the gradient's family.
                let lit = f.day == hover ? (level < 4 ? top.mix(ramp[level + 1], 0.5) : top.mix(dark ? RGB(1, 1, 1) : black, 0.15)) : nil
                // Barely shaded: the front a touch darker than the top, an end a touch more.
                let c = f.kind == 0 ? lit ?? top : (lit ?? top).mix(black, f.kind == 1 ? 0.07 : 0.13)
                var g = ctx
                if f.day == today, popX != 1 || popY != 1 {
                    // From a smaller square, never from nothing, scaled about its own centre, each axis on its own.
                    g.opacity = min(1, max(0, popX + popY))
                    g.translateBy(x: centre.x, y: centre.y)
                    g.scaleBy(x: 0.3 + 0.7 * popX, y: 0.3 + 0.7 * popY)
                    g.translateBy(x: -centre.x, y: -centre.y)
                }
                g.fill(f.path, with: .color(c.color))
                if f.kind == 0, f.day == today, t < 0.5 {
                    // Today: a coral ring a little outside the square, as the chosen theme gets, so it reads on any
                    // colour the day has. Grown about the square's centre, so it follows the square as it tips.
                    let k = 1 + 6 / max(1, f.path.boundingRect.width)
                    let ring = f.path.applying(CGAffineTransform(translationX: centre.x, y: centre.y)
                        .scaledBy(x: k, y: k).translatedBy(x: -centre.x, y: -centre.y))
                    g.stroke(ring, with: .color(RGB(hex: dark ? 0xF28E78 : 0xDA5F4C).color.opacity(1 - t * 2)), lineWidth: 1.5)
                }
            }
            for (name, at) in months {
                ctx.draw(Text(name).font(.system(size: 11)).foregroundColor(ground.mix(ink, 0.52).color), at: at, anchor: .bottomLeading)
            }
        }
    }
}
