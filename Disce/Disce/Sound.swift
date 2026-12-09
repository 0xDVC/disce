import AVFoundation
import SwiftUI

/// The few moments in Disce that make a sound, with Bencho's sounds (bencho.dev) played the way bencho.dev plays them:
/// each is a handful of notes, an oscillator or filtered noise under its own envelope, rendered here instead of in
/// Web Audio. No audio files. Quiet when the Mac's user interface sound effects are off, or Settings turns them off.
enum Sound {
    /// Practice rises over the book (Summon) and gives it back (Tuck).
    case arrive, leave
    /// The book's words turned up (Card flip), and a card laid back on the deck once rated (Card place).
    case flip, place
    /// The day's practice done (Glass).
    case done
    /// A passage marked (Rustle) and a bookmark set (Pin).
    case mark, pin
    /// A day's memories fanning out (Card fan).
    case fan
    /// A highlight given another meaning (Latch).
    case latch
    /// A book coming to the front of the shelf, or a day picked (Tock).
    case tock
    /// Today's square popping into the calendar (Pip).
    case pop

    static let key = "sounds"

    func play() { Player.shared.play(self) }

    fileprivate var notes: [Note] {
        switch self {
        case .arrive: [
            Note(hz: 600, to: 2600, ms: 560, gain: 0.018, atk: 220, noise: .bandpass, q: 1.2, lin: true),
            Note(hz: 330, to: 494, ms: 520, gain: 0.03, cut: 1600, atk: 160, lin: true),
            Note(hz: 988, ms: 420, gain: 0.02, cut: 3000, at: 540, atk: 6),
        ]
        case .leave: [
            Note(hz: 2600, to: 600, ms: 540, gain: 0.016, atk: 160, noise: .bandpass, q: 1.2, lin: true),
            Note(hz: 494, to: 294, ms: 520, gain: 0.028, cut: 1400, atk: 120, lin: true),
            Note(hz: 196, to: 165, ms: 160, gain: 0.04, cut: 800, at: 560, atk: 5, glide: 50),
        ]
        case .flip: [
            Note(hz: 900, to: 2800, ms: 260, gain: 0.03, atk: 70, noise: .bandpass, q: 1, lin: true),
            Note(hz: 3300, ms: 11, gain: 0.07, at: 300, atk: 1, noise: .bandpass, q: 4),
            Note(hz: 260, to: 190, ms: 26, gain: 0.04, wave: .triangle, cut: 1200, at: 302, atk: 1, glide: 14),
        ]
        case .place: [
            Note(hz: 2600, to: 900, ms: 220, gain: 0.024, atk: 40, noise: .bandpass, q: 1, lin: true),
            Note(hz: 1100, ms: 30, gain: 0.06, at: 240, atk: 2, noise: .lowpass, q: -3),
            Note(hz: 170, to: 130, ms: 60, gain: 0.04, cut: 700, at: 240, atk: 3, glide: 30),
            Note(hz: 3000, ms: 7, gain: 0.018, at: 244, atk: 1, noise: .bandpass, q: 4),
        ]
        case .done: [
            Note(hz: 1500, ms: 5, gain: 0.024, atk: 1, noise: .lowpass, q: -3),
            Note(hz: 392, ms: 500, gain: 0.032, atk: 3),
            Note(hz: 1081.92, ms: 235, gain: 0.0095, atk: 3),
            Note(hz: 2116.8, ms: 143, gain: 0.0032, atk: 3),
            Note(hz: 393.2, ms: 465, gain: 0.015, atk: 3),
        ]
        case .mark: [Note(hz: 3000, ms: 26, gain: 0.035, atk: 1, noise: .bandpass, q: 1.4)]
        case .fan: [
            Note(hz: 2600, ms: 10, gain: 0.05, atk: 1, noise: .bandpass, q: 3),
            Note(hz: 2900, ms: 9, gain: 0.044, at: 26, atk: 1, noise: .bandpass, q: 3),
            Note(hz: 2700, ms: 10, gain: 0.038, at: 49, atk: 1, noise: .bandpass, q: 3),
            Note(hz: 3200, ms: 8, gain: 0.032, at: 75, atk: 1, noise: .bandpass, q: 3),
            Note(hz: 3000, ms: 9, gain: 0.026, at: 98, atk: 1, noise: .bandpass, q: 3),
            Note(hz: 1800, to: 2600, ms: 120, gain: 0.012, atk: 20, noise: .bandpass, q: 1, lin: true),
        ]
        case .pop: [Note(hz: 680, to: 930, ms: 34, gain: 0.05, atk: 3)]
        case .tock: [Note(hz: 250, ms: 28, gain: 0.045, wave: .triangle, cut: 1700, atk: 10)]
        case .latch: [Note(hz: 256, ms: 90, gain: 0.058, wave: .square, cut: 2400, atk: 10)]
        case .pin: [Note(hz: 329, ms: 37, gain: 0.059, wave: .triangle, cut: 1100, atk: 6)]
        }
    }
}

/// One of Bencho's notes, with Web Audio's meanings: times in milliseconds, `to` an exponential glide of the pitch
/// (or the noise filter) over `glide` ms or the whole note, `cut` a fixed lowpass after it, `lin` a linear attack.
fileprivate struct Note {
    enum Wave { case sine, triangle, square }
    enum Filter { case lowpass, bandpass }
    var hz: Double
    var to: Double? = nil
    var ms: Double
    var gain = 0.05
    var wave = Wave.sine
    var cut: Double? = nil
    var at = 0.0
    var atk = 4.0
    var glide: Double? = nil
    var noise: Filter? = nil
    var q: Double? = nil
    var lin = false
}

private final class Player {
    static let shared = Player()
    private let engine = AVAudioEngine()
    private let format = AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 1)!
    private var voices: [AVAudioPlayerNode] = []
    private var next = 0
    private var rendered: [Sound: AVAudioPCMBuffer] = [:]

    private var on: Bool {
        let d = UserDefaults.standard
        return (d.object(forKey: Sound.key) as? Bool ?? true)
            && (d.object(forKey: "com.apple.sound.uiaudio.enabled") as? Bool ?? true)
    }

    func play(_ s: Sound) {
        guard on else { return }
        if voices.isEmpty {
            // A few voices, so a card laid down doesn't cut off the flip still ringing.
            for _ in 0..<4 {
                let v = AVAudioPlayerNode()
                engine.attach(v)
                engine.connect(v, to: engine.mainMixerNode, format: format)
                voices.append(v)
            }
        }
        if !engine.isRunning { try? engine.start() }
        guard engine.isRunning else { return }
        let buffer = rendered[s] ?? render(s.notes)
        rendered[s] = buffer
        let v = voices[next]
        next = (next + 1) % voices.count
        v.stop()
        v.scheduleBuffer(buffer)
        v.play()
    }

    /// Renders the notes the way Web Audio would play them: each source, its filters, then its envelope, summed.
    private func render(_ notes: [Note]) -> AVAudioPCMBuffer {
        let rate = format.sampleRate
        let length = notes.map { ($0.at + $0.ms) / 1000 + 0.03 }.max() ?? 0
        let frames = AVAudioFrameCount(length * rate)
        let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames)!
        buffer.frameLength = frames
        let out = buffer.floatChannelData![0]
        for i in 0..<Int(frames) { out[i] = 0 }

        for n in notes {
            let start = Int(n.at / 1000 * rate), count = Int(n.ms / 1000 * rate)
            let glide = (n.glide ?? n.ms) / 1000
            let atk = min(n.atk / 1000, n.ms / 1000 * 0.6), dur = n.ms / 1000
            var phase = 0.0
            var source = Biquad(), cut = Biquad()
            for i in 0..<count where start + i < Int(frames) {
                let t = Double(i) / rate
                // The pitch, or the noise filter's centre, glides exponentially, then holds.
                let f = n.to.map { n.hz * pow($0 / n.hz, min(t / glide, 1)) } ?? n.hz
                var x: Double
                if let kind = n.noise {
                    if i % 16 == 0 { source.set(kind, f, n.q ?? 1, rate) }
                    x = source.run(Double.random(in: -1...1))
                } else {
                    phase = (phase + f / rate).truncatingRemainder(dividingBy: 1)
                    switch n.wave {
                    case .sine: x = sin(2 * .pi * phase)
                    case .triangle: x = 1 - 4 * abs(phase - 0.5)
                    case .square: x = phase < 0.5 ? 1 : -1
                    }
                }
                if let c = n.cut {
                    if i == 0 { cut.set(.lowpass, c, 1, rate) }
                    x = cut.run(x)
                }
                // Up from silence to the peak over the attack, then an exponential fall back to silence.
                let floor = 0.0001
                let g = t < atk
                    ? (n.lin ? floor + (n.gain - floor) * t / atk : floor * pow(n.gain / floor, t / atk))
                    : n.gain * pow(floor / n.gain, (t - atk) / max(dur - atk, 1e-4))
                out[start + i] += Float(x * g)
            }
        }
        return buffer
    }
}

/// Web Audio's biquad, from the Audio EQ Cookbook: a lowpass's Q in decibels, a bandpass's as a plain ratio.
private struct Biquad {
    private var b0 = 1.0, b1 = 0.0, b2 = 0.0, a1 = 0.0, a2 = 0.0
    private var x1 = 0.0, x2 = 0.0, y1 = 0.0, y2 = 0.0

    mutating func set(_ kind: Note.Filter, _ hz: Double, _ q: Double, _ rate: Double) {
        let w = 2 * .pi * min(hz, rate * 0.49) / rate
        let alpha: Double, a0: Double
        switch kind {
        case .lowpass:
            alpha = sin(w) / (2 * pow(10, q / 20))
            a0 = 1 + alpha
            b0 = (1 - cos(w)) / 2 / a0; b1 = (1 - cos(w)) / a0; b2 = b0
        case .bandpass:
            alpha = sin(w) / (2 * max(q, 0.0001))
            a0 = 1 + alpha
            b0 = alpha / a0; b1 = 0; b2 = -alpha / a0
        }
        a1 = -2 * cos(w) / a0
        a2 = (1 - alpha) / a0
    }

    mutating func run(_ x: Double) -> Double {
        let y = b0 * x + b1 * x1 + b2 * x2 - a1 * y1 - a2 * y2
        x2 = x1; x1 = x; y2 = y1; y1 = y
        return y
    }
}
