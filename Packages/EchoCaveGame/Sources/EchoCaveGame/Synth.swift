import Foundation

/// Procedural sounds (mono Float samples). Everything is synthesised so the repo ships
/// no audio files and every sound can be tuned in code.
public enum Synth {
    public static let sampleRate = 48_000.0

    private static func samples(_ seconds: Double) -> Int { Int(seconds * sampleRate) }

    private static func noise(_ rng: inout SplitMix64) -> Double { Double.random(in: -1...1, using: &rng) }

    /// Simple one-pole low-pass state.
    private struct OnePole {
        var a: Double
        var y = 0.0
        init(cutoff: Double) { a = exp(-2 * .pi * cutoff / Synth.sampleRate) }
        mutating func run(_ x: Double) -> Double { y = (1 - a) * x + a * y; return y }
    }

    /// RBJ band-pass (constant 0 dB peak).
    public struct BandPass {
        var b0, b2, a1, a2: Double
        var x1 = 0.0, x2 = 0.0, y1 = 0.0, y2 = 0.0
        public init(center: Double, q: Double) {
            let w0 = 2 * .pi * center / Synth.sampleRate
            let alpha = sin(w0) / (2 * q)
            let a0 = 1 + alpha
            b0 = alpha / a0; b2 = -alpha / a0
            a1 = -2 * cos(w0) / a0; a2 = (1 - alpha) / a0
        }
        /// Changes the centre frequency, keeping the filter's memory (for sweeps).
        public mutating func retune(center: Double, q: Double) {
            let f = BandPass(center: center, q: q)
            b0 = f.b0; b2 = f.b2; a1 = f.a1; a2 = f.a2
        }
        public mutating func run(_ x: Double) -> Double {
            let y = b0 * x + b2 * x2 - a1 * y1 - a2 * y2
            x2 = x1; x1 = x; y2 = y1; y1 = y
            return y
        }
    }

    /// Bell-like note: a few partials with exponential decay.
    public static func bell(_ hz: Double, duration: Double = 0.9, gain: Double = 0.3) -> [Float] {
        let n = samples(duration)
        return (0..<n).map { i in
            let t = Double(i) / sampleRate
            let env = min(1, t / 0.004) * exp(-t * 5.0)
            let v = sin(2 * .pi * hz * t) + 0.35 * sin(2 * .pi * hz * 2.01 * t) * exp(-t * 4)
                + 0.15 * sin(2 * .pi * hz * 3.98 * t) * exp(-t * 8)
            return Float(gain * env * v)
        }
    }

    /// Notes played one after another (frequency, start time).
    public static func arpeggio(_ notes: [Double], spacing: Double, gain: Double = 0.25) -> [Float] {
        let total = spacing * Double(notes.count) + 1.0
        var out = [Float](repeating: 0, count: samples(total))
        for (k, f) in notes.enumerated() {
            let b = bell(f, duration: 1.0, gain: gain)
            let start = samples(spacing * Double(k))
            for i in 0..<b.count where start + i < out.count { out[start + i] += b[i] }
        }
        return out
    }

    /// Reward after finishing a stage: rising pentatonic.
    public static var stageReward: [Float] { arpeggio([523.25, 659.25, 783.99, 1046.5], spacing: 0.11) }
    /// Joy-Con found.
    public static var connected: [Float] { arpeggio([392, 587.33, 783.99], spacing: 0.09) }
    /// Moth caught.
    public static var caught: [Float] { arpeggio([880, 1318.5], spacing: 0.07, gain: 0.3) }
    /// Ready / calibration step done.
    public static var confirm: [Float] { bell(659.25, duration: 0.6, gain: 0.25) }
    /// Paused / resumed.
    public static var pause: [Float] { arpeggio([523.25, 392], spacing: 0.12, gain: 0.2) }
    public static var resume: [Float] { arpeggio([392, 523.25], spacing: 0.12, gain: 0.2) }

    /// Slow pulse while searching for the controller (one pulse, loop it).
    public static var searchPulse: [Float] {
        let n = samples(1.4)
        return (0..<n).map { i in
            let t = Double(i) / sampleRate
            let env = t < 0.35 ? sin(.pi * t / 0.35) : 0
            return Float(0.12 * env * (sin(2 * .pi * 330 * t) + 0.3 * sin(2 * .pi * 660 * t)))
        }
    }

    /// Hum used while the ping charges (loop; the app raises pitch with charge).
    public static var chargeHum: [Float] {
        let n = samples(1.0) // integer cycles of 220 Hz in 1 s: seamless loop
        return (0..<n).map { i in
            let t = Double(i) / sampleRate
            return Float(0.15 * (sin(2 * .pi * 220 * t) + 0.4 * sin(2 * .pi * 440 * t) + 0.2 * sin(2 * .pi * 660 * t)))
        }
    }

    /// Low hum near the edge of the safe spot (loop).
    public static var edgeHum: [Float] {
        let n = samples(1.0)
        return (0..<n).map { i in
            let t = Double(i) / sampleRate
            return Float(0.2 * (sin(2 * .pi * 110 * t) + 0.5 * sin(2 * .pi * 165 * t)) * (0.7 + 0.3 * sin(2 * .pi * 2 * t)))
        }
    }

    /// Swing of the net.
    public static func whoosh(seed: UInt64 = 1) -> [Float] {
        var rng = SplitMix64(seed: seed)
        let n = samples(0.35)
        var bp = BandPass(center: 500, q: 1.2)
        var out = [Float](repeating: 0, count: n)
        for i in 0..<n {
            let t = Double(i) / sampleRate
            if i % 256 == 0 { bp.retune(center: 500 + 2500 * min(1, t / 0.3), q: 1.2) }
            out[i] = Float(0.5 * sin(.pi * min(1, t / 0.35)) * bp.run(noise(&rng)))
        }
        return out
    }

    /// Body hitting rock.
    public static func thud(seed: UInt64 = 2) -> [Float] {
        var rng = SplitMix64(seed: seed)
        var lp = OnePole(cutoff: 400)
        let n = samples(0.3)
        return (0..<n).map { i in
            let t = Double(i) / sampleRate
            let body = sin(2 * .pi * (75 - 25 * t) * t) * exp(-t * 18)
            let grit = lp.run(noise(&rng)) * exp(-t * 40)
            return Float(0.6 * body + 0.5 * grit)
        }
    }

    /// One footstep on a surface.
    public static func footstep(_ surface: Surface, seed: UInt64) -> [Float] {
        var rng = SplitMix64(seed: seed)
        let n = samples(surface == .water ? 0.35 : 0.18)
        var out = [Float](repeating: 0, count: n)
        switch surface {
        case .sand, .mud:
            // Many tiny grain impacts.
            var bp = BandPass(center: surface == .sand ? 3000 : 900, q: 0.8)
            for i in 0..<n {
                let t = Double(i) / sampleRate
                let grains = Double.random(in: 0...1, using: &rng) < 0.08 ? noise(&rng) : 0
                out[i] = Float(0.7 * bp.run(grains + 0.2 * noise(&rng)) * exp(-t * 22))
            }
        case .water:
            var bp = BandPass(center: 700, q: 2)
            for i in 0..<n {
                let t = Double(i) / sampleRate
                if i % 128 == 0 { bp.retune(center: 500 + 1500 * t / 0.35, q: 2) }
                out[i] = Float(0.6 * bp.run(noise(&rng)) * exp(-t * 9) * min(1, t / 0.01))
            }
        default:
            // Hard rock: a click and a short knock.
            var bp = BandPass(center: 1800, q: 1.5)
            for i in 0..<n {
                let t = Double(i) / sampleRate
                out[i] = Float(0.5 * bp.run(noise(&rng)) * exp(-t * 60) + 0.3 * sin(2 * .pi * 160 * t) * exp(-t * 35))
            }
        }
        return out
    }

    /// Small bright chirp a moth makes when a ping touches it or when it calls.
    public static func mothChirp(_ hz: Double, loud: Bool = false) -> [Float] {
        let n = samples(0.25)
        return (0..<n).map { i in
            let t = Double(i) / sampleRate
            let f = hz * 2 * (1 + 0.15 * sin(2 * .pi * 18 * t))
            return Float((loud ? 0.4 : 0.2) * sin(2 * .pi * f * t) * sin(.pi * t / 0.25))
        }
    }

    /// Soft looping song of a caught moth (2 s, seamless).
    public static func mothSong(_ hz: Double) -> [Float] {
        let n = samples(2.0)
        let f = (hz * 2).rounded() / 2   // integer cycles in 2 s
        return (0..<n).map { i in
            let t = Double(i) / sampleRate
            let vib = 0.004 * sin(2 * .pi * 5 * t)
            let trem = 0.75 + 0.25 * sin(2 * .pi * 0.5 * t)
            return Float(0.12 * trem * (sin(2 * .pi * f * t * (1 + vib)) + 0.25 * sin(4 * .pi * f * t)))
        }
    }

    /// Loose rock falling away (the exit opening).
    public static func rubble(seed: UInt64 = 3) -> [Float] {
        var rng = SplitMix64(seed: seed)
        var lp = OnePole(cutoff: 700)
        let n = samples(1.8)
        var out = [Float](repeating: 0, count: n)
        for i in 0..<n {
            let t = Double(i) / sampleRate
            out[i] = Float(0.5 * lp.run(noise(&rng)) * exp(-t * 1.8))
        }
        // Individual stones.
        for _ in 0..<14 {
            let start = Int.random(in: 0..<(n - samples(0.1)), using: &rng)
            let f = Double.random(in: 300...1200, using: &rng)
            for i in 0..<samples(0.08) {
                let t = Double(i) / sampleRate
                out[start + i] += Float(0.35 * sin(2 * .pi * f * t) * exp(-t * 60))
            }
        }
        return out
    }

    /// Bat echolocation calls (slowed into hearing range), looped while it flies.
    public static var batCalls: [Float] {
        let n = samples(1.0)
        var out = [Float](repeating: 0, count: n)
        for k in 0..<12 {
            let start = samples(Double(k) / 12)
            var phase = 0.0
            for i in 0..<samples(0.008) where start + i < n {
                let t = Double(i) / sampleRate
                let f = 7000 - 3500 * t / 0.008
                phase += 2 * .pi * f / sampleRate
                out[start + i] = Float(0.25 * sin(phase) * sin(.pi * t / 0.008))
            }
        }
        return out
    }

    /// Air moving through the exit passage (4 s loop).
    public static var wind: [Float] {
        var rng = SplitMix64(seed: 4)
        var lp1 = OnePole(cutoff: 300), lp2 = OnePole(cutoff: 300)
        let n = samples(4.0)
        var out = (0..<n).map { i -> Float in
            let t = Double(i) / sampleRate
            return Float(1.2 * lp2.run(lp1.run(noise(&rng))) * (0.7 + 0.3 * sin(2 * .pi * 0.25 * t)))
        }
        // Crossfade the end into the start for a seamless loop.
        let fade = samples(0.2)
        for i in 0..<fade {
            let w = Float(i) / Float(fade)
            out[i] = out[i] * w + out[n - fade + i] * (1 - w)
        }
        return Array(out[0..<(n - fade)])
    }
}
