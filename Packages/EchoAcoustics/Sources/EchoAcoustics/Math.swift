import Foundation

// Small vector helpers. Kept free of the `simd` module so the package also
// builds and tests on Linux.

public typealias Vec2 = SIMD2<Float>
public typealias Vec3 = SIMD3<Float>

func dot(_ a: Vec3, _ b: Vec3) -> Float { a.x * b.x + a.y * b.y + a.z * b.z }
func dot2(_ a: Vec2, _ b: Vec2) -> Float { a.x * b.x + a.y * b.y }
func cross2(_ a: Vec2, _ b: Vec2) -> Float { a.x * b.y - a.y * b.x }
func length(_ a: Vec3) -> Float { dot(a, a).squareRoot() }
func length2(_ a: Vec2) -> Float { dot2(a, a).squareRoot() }
func normalize(_ a: Vec3) -> Vec3 {
    let l = length(a)
    return l > 1e-9 ? a / l : Vec3(1, 0, 0)
}
func xy(_ v: Vec3) -> Vec2 { Vec2(v.x, v.y) }
func clamp(_ x: Float, _ lo: Float, _ hi: Float) -> Float { min(max(x, lo), hi) }

/// Unit vector for a yaw (radians, 0 = +y "north", positive = turning right/clockwise
/// seen from above, toward +x) and pitch (radians, positive = up).
public func directionVector(yaw: Float, pitch: Float) -> Vec3 {
    let cp = cos(pitch)
    return Vec3(sin(yaw) * cp, cos(yaw) * cp, sin(pitch))
}

/// Small, fast, deterministic random generator (xorshift64*), usable on the audio thread.
public struct FastRandom {
    var state: UInt64
    public init(seed: UInt64 = 0x9E37_79B9_7F4A_7C15) { state = seed == 0 ? 1 : seed }
    public mutating func next() -> UInt64 {
        state ^= state >> 12
        state ^= state << 25
        state ^= state >> 27
        return state &* 2_685_821_657_736_338_717
    }
    /// Uniform in [0, 1).
    public mutating func unit() -> Float { Float(next() >> 40) / Float(1 << 24) }
    /// Uniform in [-1, 1).
    public mutating func bipolar() -> Float { unit() * 2 - 1 }
    /// Uniform direction on the unit sphere.
    public mutating func unitVector() -> Vec3 {
        let z = bipolar()
        let phi = unit() * 2 * .pi
        let r = (1 - z * z).squareRoot()
        return Vec3(r * cos(phi), r * sin(phi), z)
    }
    /// Cosine-weighted (Lambertian) direction around normal n.
    public mutating func lambertian(around n: Vec3) -> Vec3 {
        let v = unitVector() + n
        return length(v) < 1e-6 ? n : normalize(v)
    }
}
