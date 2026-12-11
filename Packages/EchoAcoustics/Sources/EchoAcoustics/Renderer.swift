import Foundation

/// Sample storage a voice reads from: either a fixed one-shot buffer that
/// starts at an absolute frame, or a ring buffer a live emitter writes into.
final class SampleStore {
    var bands: [[Float]]
    let isRing: Bool
    /// One-shot: absolute frame of sample 0. Ring: absolute frame of the next sample to be written.
    var origin: Int64
    let mask: Int

    /// One-shot store from band-split buffers.
    init(oneShot bands: [[Float]], startFrame: Int64) {
        self.bands = bands; isRing = false; origin = startFrame; mask = 0
    }
    /// Ring store with `bandCount` bands and capacity 2^log2Size samples.
    init(ringBands bandCount: Int, log2Size: Int = 17) {
        let n = 1 << log2Size
        bands = [[Float]](repeating: [Float](repeating: 0, count: n), count: bandCount)
        isRing = true; origin = 0; mask = n - 1
    }

    var bandCount: Int { bands.count }
    var length: Int { bands.first?.count ?? 0 }

    /// Value of `band` at a fractional absolute frame (linear interpolation).
    @inline(__always) func read(_ band: Int, _ pos: Double) -> Float {
        if isRing {
            let newest = Double(origin - 1)
            if pos > newest || pos < newest - Double(mask) + 1 { return 0 }
            let i0 = Int(pos.rounded(.down))
            let f = Float(pos - Double(i0))
            let b = bands[band]
            return b[i0 & mask] * (1 - f) + b[(i0 + 1) & mask] * f
        } else {
            let rel = pos - Double(origin)
            if rel < 0 || rel >= Double(length - 1) { return 0 }
            let i0 = Int(rel)
            let f = Float(rel - Double(i0))
            let b = bands[band]
            return b[i0] * (1 - f) + b[i0 + 1] * f
        }
    }
    /// Absolute frame after which a one-shot store is silent.
    var endFrame: Int64 { isRing ? .max : origin + Int64(length) }
}

/// One path of sound into the ears: reads a store with a delay, applies
/// band gains, then the binaural model for its arrival direction.
final class Voice {
    let store: SampleStore
    var key: Int
    var gain: BandGains            // current
    var targetGain: BandGains
    var delay: Double              // samples, current
    var targetDelay: Double
    /// Change of delay per output sample (moving reflector Doppler on one-shots).
    var delayRate: Double = 0
    var direction: Vec3
    var shadowL = HeadShadow(), shadowR = HeadShadow()
    var itdL: Float = 0, itdR: Float = 0
    var pinnaDelays: [Float] = [0, 0, 0, 0]
    var pinnaGains: [Float] = [0, 0, 0, 0]
    var dying = false
    var primed = false

    init(store: SampleStore, key: Int, gain: BandGains, delay: Double, direction: Vec3, fadeIn: Bool) {
        self.store = store; self.key = key
        self.targetGain = gain
        self.gain = fadeIn ? .zero : gain
        self.delay = delay; self.targetDelay = delay
        self.direction = direction
    }
}

/// Mixes all voices into a stereo pair. Lives on the audio thread.
final class BinauralMixer {
    let sampleRate: Float
    var speedOfSound: Float = 343
    var pinnaAmount: Float = 0.35
    var voices: [Voice] = []
    var frame: Int64 = 0
    var head = HeadPose(position: .zero)
    let omega0: Float

    init(sampleRate: Float) {
        self.sampleRate = sampleRate
        omega0 = BinauralParams.omega0()
        voices.reserveCapacity(512)
    }

    func updateBinaural(_ v: Voice) {
        let (az, el) = head.headRelative(v.direction)
        let p = BinauralParams(azimuth: az, elevation: el, sampleRate: sampleRate, speedOfSound: speedOfSound, pinnaAmount: pinnaAmount)
        v.shadowL.set(alpha: p.shadowAlphaL, omega0: omega0, sampleRate: sampleRate)
        v.shadowR.set(alpha: p.shadowAlphaR, omega0: omega0, sampleRate: sampleRate)
        v.itdL = p.delayL; v.itdR = p.delayR
        for k in 0..<4 { v.pinnaDelays[k] = p.pinnaDelays[k]; v.pinnaGains[k] = p.pinnaGains[k] }
    }

    /// Adds `frames` samples of every voice into left/right (which the caller zeroes).
    func render(left: UnsafeMutablePointer<Float>, right: UnsafeMutablePointer<Float>, frames: Int) {
        let blockEnd = frame + Int64(frames)
        let invN = 1 / Double(frames)
        for v in voices {
            // Skip one-shot voices not yet sounding or already finished.
            if !v.store.isRing {
                let firstRead = Double(frame) - v.delay - 64
                let lastRead = Double(blockEnd) - v.targetDelay - Double(frames) * abs(v.delayRate) + 64
                if lastRead < Double(v.store.origin) { continue }
                if firstRead > Double(v.store.endFrame) { v.dying = true; v.targetGain = .zero; v.gain = .zero; continue }
            }
            let oldItdL = v.itdL, oldItdR = v.itdR
            let wasPrimed = v.primed
            updateBinaural(v)
            v.primed = true
            let itdL0 = wasPrimed ? oldItdL : v.itdL, itdR0 = wasPrimed ? oldItdR : v.itdR
            let g0 = v.gain, g1 = v.targetGain
            let d0 = v.delay
            let d1 = v.targetDelay
            let nb = v.store.bandCount
            for i in 0..<frames {
                let a = Double(i) * invN
                let af = Float(a)
                var d = d0 + (d1 - d0) * a
                if v.delayRate != 0 { d += v.delayRate * Double(i) }
                let base = Double(frame + Int64(i)) - d
                let gl = g0.low + (g1.low - g0.low) * af
                let gm = g0.mid + (g1.mid - g0.mid) * af
                let gh = g0.high + (g1.high - g0.high) * af
                let il = Double(itdL0 + (v.itdL - itdL0) * af)
                let ir = Double(itdR0 + (v.itdR - itdR0) * af)
                @inline(__always) func sample(_ pos: Double) -> Float {
                    if nb == 1 { return v.store.read(0, pos) * gm }
                    return v.store.read(0, pos) * gl + v.store.read(1, pos) * gm + v.store.read(2, pos) * gh
                }
                var xl = sample(base - il)
                var xr = sample(base - ir)
                for k in 0..<4 {
                    let pd = Double(v.pinnaDelays[k]), pg = v.pinnaGains[k]
                    xl += pg * sample(base - il - pd)
                    xr += pg * sample(base - ir - pd)
                }
                left[i] += v.shadowL.process(xl)
                right[i] += v.shadowR.process(xr)
            }
            v.gain = g1
            v.delay = d1 + v.delayRate * Double(frames)
            v.targetDelay = v.delay
        }
        voices.removeAll { $0.dying && $0.gain.max == 0 }
        frame = blockEnd
    }
}

/// Builds the diffuse tail for one sound event: per direction sector, noise
/// whose per-band envelope follows the traced energy histogram, scaled by the
/// source signal's energy in that band.
enum TailSynth {
    static func sectorBuffers(field: LateField, signalBandEnergy: BandGains, amplitude: Float,
                              sampleRate: Float, seed: UInt64) -> [(Int, [Float])] {
        let binSamples = max(1, Int(field.binDuration * sampleRate))
        let n = field.binCount * binSamples
        var out: [(Int, [Float])] = []
        for s in 0..<LateField.sectorCount {
            let bins = field.intensity[s]
            if bins.allSatisfy({ $0.max <= 0 }) { continue }
            // Unit-variance noise per band.
            var rng = FastRandom(seed: seed &+ UInt64(s) &* 977)
            var white = [Float](repeating: 0, count: n)
            for i in 0..<n { white[i] = rng.bipolar() }
            let split = BandSplitter.split(white, sampleRate: sampleRate)
            var buf = [Float](repeating: 0, count: n)
            for b in 0..<3 {
                var v: Float = 0
                for x in split[b] { v += x * x }
                let norm = 1 / max((v / Float(n)).squareRoot(), 1e-9)
                // Envelope per bin: variance per sample = E_signal · I_bin / binSamples.
                var env = [Float](repeating: 0, count: field.binCount)
                for j in 0..<field.binCount {
                    env[j] = (signalBandEnergy[b] * bins[j][b] / Float(binSamples)).squareRoot() * amplitude
                }
                for j in 0..<field.binCount {
                    let e0 = env[j], e1 = j + 1 < field.binCount ? env[j + 1] : 0
                    if e0 == 0 && e1 == 0 { continue }
                    for k in 0..<binSamples {
                        let i = j * binSamples + k
                        let e = e0 + (e1 - e0) * Float(k) / Float(binSamples)
                        buf[i] += split[b][i] * norm * e
                    }
                }
            }
            out.append((s, buf))
        }
        return out
    }
}
