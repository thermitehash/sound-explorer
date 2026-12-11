import Foundation

/// Hold-to-charge, fire-on-release sonar ping.
///
/// Press the trigger: `begin(at:)`. Release: `release(at:)` returns the ping
/// strength 0…1. Strength rises with hold time along an ease-out curve and
/// stops rising at `fullChargeTime`. Taps shorter than `minimumHold` still
/// fire a faint ping, so a quick click is always answered.
public struct PingCharge: Sendable {
    public var fullChargeTime: Double
    public var minimumStrength: Float
    public private(set) var pressedAt: Double?

    public init(fullChargeTime: Double = 1.2, minimumStrength: Float = 0.08) {
        self.fullChargeTime = fullChargeTime
        self.minimumStrength = minimumStrength
    }

    public var isCharging: Bool { pressedAt != nil }

    public mutating func begin(at time: Double) {
        if pressedAt == nil { pressedAt = time }
    }

    /// Strength the ping would have if released now (for a charging hum or rumble).
    public func strength(at time: Double) -> Float {
        guard let p = pressedAt else { return 0 }
        let x = Float(clamp(Float((time - p) / fullChargeTime), 0, 1))
        let eased = 1 - (1 - x) * (1 - x)
        return minimumStrength + (1 - minimumStrength) * eased
    }

    /// True once holding longer makes no difference.
    public func isFullyCharged(at time: Double) -> Bool {
        guard let p = pressedAt else { return false }
        return time - p >= fullChargeTime
    }

    public mutating func release(at time: Double) -> Float? {
        guard pressedAt != nil else { return nil }
        let s = strength(at: time)
        pressedAt = nil
        return s
    }

    public mutating func cancel() { pressedAt = nil }
}

/// The sound the sonar emits, and how loud.
public enum PingSignal {
    /// Source level (dB relative to full scale at 1 m) for a strength.
    /// A full charge is 36 dB (≈ 63×) louder than a minimal tap, which is
    /// what lets echoes from far walls rise above the hearing floor.
    public static func levelDB(strength s: Float) -> Float { -36 + 36 * clamp(s, 0, 1) }
    public static func amplitude(strength s: Float) -> Float { powf(10, levelDB(strength: s) / 20) }

    /// Distance (m) beyond which echoes off a typical wall fall below the
    /// hearing floor: spreading loss only, so this is an upper bound.
    public static func audibleRange(strength s: Float, floorDB: Float = -66) -> Float {
        min(powf(10, (levelDB(strength: s) - floorDB) / 20), 600)
    }

    /// A short downward frequency sweep, like a bat's FM call: 9 kHz down to
    /// 700 Hz with a hyperbolic (linear-period) sweep, plus a soft click at
    /// the start. A stronger charge gives a longer call (3 – 12 ms), carrying
    /// more energy, as bats lengthen calls when searching far away.
    public static func waveform(strength s: Float, sampleRate: Float) -> [Float] {
        let dur = 0.003 + 0.009 * clamp(s, 0, 1)
        let n = Int(dur * sampleRate)
        let f0: Float = 9000, f1: Float = 700
        var out = [Float](repeating: 0, count: n)
        var phase: Float = 0
        for i in 0..<n {
            let x = Float(i) / Float(n)
            let f = 1 / (1 / f0 + (1 / f1 - 1 / f0) * x)
            phase += 2 * .pi * f / sampleRate
            // Tukey-style window: quick rise, smooth fall.
            let rise = min(1, x / 0.1)
            let fall = x > 0.6 ? 0.5 * (1 + cos(.pi * (x - 0.6) / 0.4)) : 1
            out[i] = sin(phase) * rise * fall
        }
        // Click: 0.4 ms decaying burst.
        let click = Int(0.0004 * sampleRate)
        var rng = FastRandom(seed: 7)
        for i in 0..<min(click, n) {
            out[i] += 0.5 * rng.bipolar() * (1 - Float(i) / Float(click))
        }
        return out
    }
}
