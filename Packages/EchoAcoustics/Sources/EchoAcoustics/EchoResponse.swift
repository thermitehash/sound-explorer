import Foundation

/// One sound path from a source to the listener: the direct sound, a
/// reflection chain, a bounce off a reflector, or a path bent around an edge.
public struct Arrival: Sendable {
    public enum Kind: Sendable, Equatable {
        case direct
        case reflection(order: Int)
        case reflector(id: String)
        case diffraction
    }
    public var kind: Kind
    /// Travel time in seconds.
    public var delay: Float
    /// Total path length in metres.
    public var pathLength: Float
    /// Amplitude per band at the listener for a unit source (spreading, air,
    /// surface reflection, directivity and diffraction all included).
    public var gain: BandGains
    /// World-space unit vector pointing from the listener toward where this
    /// sound arrives from (the last reflection point, or the source).
    public var direction: Vec3
    /// Surfaces hit in order (indices into `CaveMap.surfaces`). Identifies the
    /// path so a moving source's path can be followed smoothly over time.
    public var surfaces: [Int]
    /// Stable key for path identity.
    public var key: Int

    public init(kind: Kind, delay: Float, pathLength: Float, gain: BandGains, direction: Vec3, surfaces: [Int], key: Int) {
        self.kind = kind; self.delay = delay; self.pathLength = pathLength
        self.gain = gain; self.direction = direction; self.surfaces = surfaces; self.key = key
    }
}

/// Diffuse sound energy arriving over time, from the stochastic tracer.
/// `intensity[sector][bin]` is per-band intensity (for a unit source)
/// arriving in that time bin from that horizontal direction sector.
public struct LateField: Sendable {
    public static let sectorCount = 8
    public var binDuration: Float
    public var intensity: [[BandGains]]

    public init(binDuration: Float, binCount: Int) {
        self.binDuration = binDuration
        intensity = Array(repeating: Array(repeating: .zero, count: binCount), count: LateField.sectorCount)
    }

    public var binCount: Int { intensity.first?.count ?? 0 }

    /// World-space direction of a sector's centre.
    public static func sectorDirection(_ s: Int) -> Vec3 {
        let yaw = Float(s) / Float(sectorCount) * 2 * .pi
        return directionVector(yaw: yaw, pitch: 0)
    }
    static func sector(for dir: Vec3) -> Int {
        var yaw = atan2(dir.x, dir.y)
        if yaw < 0 { yaw += 2 * .pi }
        return Int((yaw / (2 * .pi) * Float(sectorCount)).rounded()) % sectorCount
    }

    /// Total energy per band, summed over sectors and time.
    public var totalEnergy: BandGains {
        var e = BandGains.zero
        for s in intensity { for b in s { e += b } }
        return e
    }

    /// Time (s) at which the band's energy decay curve (Schroeder backward
    /// integration) has fallen 60 dB, extrapolated from the −5…−25 dB range.
    public func reverbTime(band: Int) -> Float? {
        var e = [Float](repeating: 0, count: binCount)
        for s in intensity { for (i, b) in s.enumerated() { e[i] += b[band] } }
        var cum = [Float](repeating: 0, count: binCount + 1)
        for i in stride(from: binCount - 1, through: 0, by: -1) { cum[i] = cum[i + 1] + e[i] }
        guard cum[0] > 0 else { return nil }
        var t5: Float? = nil, t25: Float? = nil
        for i in 0..<binCount {
            let db = 10 * log10(max(cum[i], 1e-30) / cum[0])
            if t5 == nil && db <= -5 { t5 = Float(i) * binDuration }
            if t25 == nil && db <= -25 { t25 = Float(i) * binDuration; break }
        }
        guard let a = t5, let b = t25, b > a else { return nil }
        return (b - a) * 3
    }
}

/// Everything the listener hears from one sound event.
public struct EchoResponse: Sendable {
    public var early: [Arrival]
    public var late: LateField?
    public init(early: [Arrival], late: LateField?) { self.early = early; self.late = late }
}
