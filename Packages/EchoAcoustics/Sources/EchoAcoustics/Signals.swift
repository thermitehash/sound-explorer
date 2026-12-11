import Foundation

/// A continuous sound made by something in the cave.
public enum EmitterSignal: Sendable {
    /// A song-moth: trilled chirps around `pitch` Hz.
    case songMoth(pitch: Float)
    /// Water dripping into a pool: bubble resonances at random intervals.
    case drip(rate: Float)
    /// Any looping sample buffer at the engine's sample rate.
    case loop([Float])
    /// Steady filtered noise, like a breeze through a gap or a waterfall.
    case rush(centre: Float)
}

/// Produces samples for an emitter, one at a time, on the audio thread.
struct SignalGenerator {
    let signal: EmitterSignal
    let sampleRate: Float
    var rng: FastRandom
    var t: Int = 0
    // song moth
    var phase: Float = 0
    var vibrato: Float = 0
    // drip
    var nextDrip: Int = 0
    var dripAge: Int = Int.max / 2
    var dripFreq: Float = 1500
    var dripDecay: Float = 0.02
    var dripPhase: Float = 0
    // loop
    var loopIndex = 0
    // rush
    var bp: Biquad

    init(signal: EmitterSignal, sampleRate: Float, seed: UInt64) {
        self.signal = signal
        self.sampleRate = sampleRate
        rng = FastRandom(seed: seed)
        if case let .rush(centre) = signal {
            bp = .bandPass(centre, q: 0.8, sampleRate: sampleRate)
        } else {
            bp = Biquad()
        }
    }

    mutating func next() -> Float {
        defer { t += 1 }
        switch signal {
        case let .songMoth(pitch):
            // Phrase: 0.7 s of trilling (14 chirps/s), then 0.5 s of silence.
            let time = Float(t) / sampleRate
            let phrase = time.truncatingRemainder(dividingBy: 1.2)
            vibrato += 2 * .pi * 6 / sampleRate
            let f = pitch * (1 + 0.03 * sin(vibrato))
            phase += 2 * .pi * f / sampleRate
            if phase > 2 * .pi { phase -= 2 * .pi }
            guard phrase < 0.7 else { return 0 }
            let chirpPos = (phrase * 14).truncatingRemainder(dividingBy: 1)
            let env = chirpPos < 0.6 ? sin(.pi * chirpPos / 0.6) : 0
            return env * (sin(phase) + 0.35 * sin(2 * phase) + 0.15 * sin(3 * phase)) * 0.6
        case let .drip(rate):
            if t >= nextDrip {
                // Minnaert resonance of the bubble a drop traps: f·r ≈ 3.26 m/s in water.
                let radius = 0.0012 + 0.0018 * rng.unit()
                dripFreq = 3.26 / radius
                dripDecay = 0.012 + 0.02 * rng.unit()
                dripAge = 0
                dripPhase = 0
                let mean = 1 / max(rate, 0.05)
                nextDrip = t + Int(sampleRate * mean * (0.5 + rng.unit()))
            }
            let age = Float(dripAge) / sampleRate
            dripAge += 1
            if age > 0.15 { return 0 }
            // The pitch rises as the bubble's surface flattens.
            let f = dripFreq * (1 + 0.6 * age / 0.05)
            dripPhase += 2 * .pi * f / sampleRate
            return sin(dripPhase) * exp(-age / dripDecay) * 0.8
        case let .loop(buf):
            guard !buf.isEmpty else { return 0 }
            let v = buf[loopIndex]
            loopIndex = (loopIndex + 1) % buf.count
            return v
        case .rush:
            return bp.process(rng.bipolar()) * 0.8
        }
    }
}
