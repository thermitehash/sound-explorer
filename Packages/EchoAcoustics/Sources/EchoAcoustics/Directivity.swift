import Foundation

/// How strongly a source radiates in each direction, per band (amplitude).
public enum Directivity: Sendable {
    /// Same in all directions (a moth's song, a drip).
    case omni
    /// A beam along `axis`, like a torch. Amplitude falls off as
    /// ((1 + cos θ) / 2)^n with a larger n (narrower beam) in higher bands,
    /// because a fixed-size emitter is more directional at short wavelengths.
    case beam(axis: Vec3, exponents: BandGains)

    /// The sonar "torch": broad in the lows, tight in the highs.
    public static func sonarBeam(axis: Vec3) -> Directivity {
        .beam(axis: normalize(axis), exponents: BandGains(0.8, 3, 9))
    }

    public func gain(toward dir: Vec3) -> BandGains {
        switch self {
        case .omni:
            return .one
        case let .beam(axis, n):
            let c = clamp(dot(axis, normalize(dir)), -1, 1)
            let base = max((1 + c) / 2, 1e-4)
            return n.map { powf(base, $0) }
        }
    }

    /// Fraction of power radiated relative to an omni source of the same on-axis level.
    public var relativePower: BandGains {
        switch self {
        case .omni: return .one
        case let .beam(_, n):
            // ∫ ((1+c)/2)^(2n) dΩ / 4π  =  1 / (2n + 1)
            return n.map { 1 / (2 * $0 + 1) }
        }
    }
}
