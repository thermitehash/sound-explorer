import Foundation

/// Second-order IIR section (RBJ cookbook), transposed direct form II.
public struct Biquad {
    var b0: Float = 1, b1: Float = 0, b2: Float = 0, a1: Float = 0, a2: Float = 0
    var z1: Float = 0, z2: Float = 0

    public init() {}

    public static func lowPass(_ f: Float, q: Float = 0.7071, sampleRate: Float) -> Biquad {
        var s = Biquad()
        let w = 2 * Float.pi * f / sampleRate, cw = cos(w), alpha = sin(w) / (2 * q)
        let a0 = 1 + alpha
        s.b0 = (1 - cw) / 2 / a0; s.b1 = (1 - cw) / a0; s.b2 = s.b0
        s.a1 = -2 * cw / a0; s.a2 = (1 - alpha) / a0
        return s
    }
    public static func highPass(_ f: Float, q: Float = 0.7071, sampleRate: Float) -> Biquad {
        var s = Biquad()
        let w = 2 * Float.pi * f / sampleRate, cw = cos(w), alpha = sin(w) / (2 * q)
        let a0 = 1 + alpha
        s.b0 = (1 + cw) / 2 / a0; s.b1 = -(1 + cw) / a0; s.b2 = s.b0
        s.a1 = -2 * cw / a0; s.a2 = (1 - alpha) / a0
        return s
    }
    public static func bandPass(_ f: Float, q: Float, sampleRate: Float) -> Biquad {
        var s = Biquad()
        let w = 2 * Float.pi * f / sampleRate, cw = cos(w), alpha = sin(w) / (2 * q)
        let a0 = 1 + alpha
        s.b0 = alpha / a0; s.b1 = 0; s.b2 = -alpha / a0
        s.a1 = -2 * cw / a0; s.a2 = (1 - alpha) / a0
        return s
    }

    @inline(__always) public mutating func process(_ x: Float) -> Float {
        let y = b0 * x + z1
        z1 = b1 * x - a1 * y + z2
        z2 = b2 * x - a2 * y
        return y
    }
}

/// Splits a signal into the three simulation bands. low = LP(500 Hz),
/// high = HP(2 kHz), mid = input − low − high, so the bands always sum back
/// to the original signal exactly.
public struct BandSplitter {
    var lp: Biquad
    var hp: Biquad
    public init(sampleRate: Float) {
        lp = .lowPass(BandGains.crossovers.0, sampleRate: sampleRate)
        hp = .highPass(BandGains.crossovers.1, sampleRate: sampleRate)
    }
    @inline(__always) public mutating func split(_ x: Float) -> (Float, Float, Float) {
        let l = lp.process(x), h = hp.process(x)
        return (l, x - l - h, h)
    }
    /// Splits a whole buffer into three band buffers.
    public static func split(_ x: [Float], sampleRate: Float) -> [[Float]] {
        var s = BandSplitter(sampleRate: sampleRate)
        var out = [[Float]](repeating: [Float](repeating: 0, count: x.count), count: 3)
        for i in 0..<x.count {
            let (l, m, h) = s.split(x[i])
            out[0][i] = l; out[1][i] = m; out[2][i] = h
        }
        return out
    }
}

/// First-order head-shadow filter from Brown & Duda's spherical-head model:
/// H(s) = (1 + α s/(2ω₀)) / (1 + s/(2ω₀)), ω₀ = c/a. α near 2 boosts highs on
/// the side facing the sound; α near 0.1 cuts them behind the head. Bilinear
/// transform with prewarping.
public struct HeadShadow {
    var b0: Float = 1, b1: Float = 0, a1: Float = 0
    var z: Float = 0
    public init() {}

    public mutating func set(alpha: Float, omega0: Float, sampleRate: Float) {
        let k = 2 * sampleRate
        let w = 2 * omega0
        // Analog: (w + α s) / (w + s)
        let n0 = w + alpha * k, n1 = w - alpha * k
        let d0 = w + k, d1 = w - k
        b0 = n0 / d0; b1 = n1 / d0; a1 = d1 / d0
    }
    @inline(__always) public mutating func process(_ x: Float) -> Float {
        let y = b0 * x + z
        z = b1 * x - a1 * y
        return y
    }
}

/// Simple peak limiter with a tanh knee, so loud close sounds never clip.
@inline(__always) public func softClip(_ x: Float) -> Float {
    let a = abs(x)
    if a < 0.8 { return x }
    let s: Float = x < 0 ? -1 : 1
    return s * (0.8 + 0.2 * tanh((a - 0.8) / 0.2))
}
