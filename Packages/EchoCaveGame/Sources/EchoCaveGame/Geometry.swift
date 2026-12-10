import Foundation

// World frame shared with the acoustics engine:
// metres, x = east, y = north, z = up, floor at z = 0.
// Headings are radians, 0 = north (+y), positive = clockwise (pi/2 = east).
// Pitch is radians, positive = up.

public struct Vec2: Equatable, Hashable, Sendable {
    public var x: Double
    public var y: Double
    public init(_ x: Double, _ y: Double) { self.x = x; self.y = y }

    public static let zero = Vec2(0, 0)
    public static func + (a: Vec2, b: Vec2) -> Vec2 { Vec2(a.x + b.x, a.y + b.y) }
    public static func - (a: Vec2, b: Vec2) -> Vec2 { Vec2(a.x - b.x, a.y - b.y) }
    public static func * (a: Vec2, s: Double) -> Vec2 { Vec2(a.x * s, a.y * s) }
    public static prefix func - (a: Vec2) -> Vec2 { Vec2(-a.x, -a.y) }

    public func dot(_ b: Vec2) -> Double { x * b.x + y * b.y }
    public func cross(_ b: Vec2) -> Double { x * b.y - y * b.x }
    public var length: Double { (x * x + y * y).squareRoot() }
    public var normalized: Vec2 {
        let l = length
        return l > 1e-12 ? Vec2(x / l, y / l) : .zero
    }
    /// Unit vector for a heading (0 = north, clockwise).
    public static func heading(_ h: Double) -> Vec2 { Vec2(sin(h), cos(h)) }
    /// Heading of this vector (0 = north, clockwise).
    public var heading: Double { atan2(x, y) }
}

public struct Vec3: Equatable, Hashable, Sendable {
    public var x: Double
    public var y: Double
    public var z: Double
    public init(_ x: Double, _ y: Double, _ z: Double) { self.x = x; self.y = y; self.z = z }
    public init(_ v: Vec2, z: Double) { self.init(v.x, v.y, z) }

    public static let zero = Vec3(0, 0, 0)
    public static func + (a: Vec3, b: Vec3) -> Vec3 { Vec3(a.x + b.x, a.y + b.y, a.z + b.z) }
    public static func - (a: Vec3, b: Vec3) -> Vec3 { Vec3(a.x - b.x, a.y - b.y, a.z - b.z) }
    public static func * (a: Vec3, s: Double) -> Vec3 { Vec3(a.x * s, a.y * s, a.z * s) }

    public var xy: Vec2 { Vec2(x, y) }
    public func dot(_ b: Vec3) -> Double { x * b.x + y * b.y + z * b.z }
    public var length: Double { (x * x + y * y + z * z).squareRoot() }
    public var normalized: Vec3 {
        let l = length
        return l > 1e-12 ? self * (1 / l) : .zero
    }
    /// Unit direction for a heading and pitch.
    public static func direction(heading: Double, pitch: Double) -> Vec3 {
        Vec3(sin(heading) * cos(pitch), cos(heading) * cos(pitch), sin(pitch))
    }
}

/// Wraps an angle into (-pi, pi].
public func wrapAngle(_ a: Double) -> Double {
    var r = a.truncatingRemainder(dividingBy: 2 * .pi)
    if r > .pi { r -= 2 * .pi }
    if r <= -.pi { r += 2 * .pi }
    return r
}

public struct Segment: Equatable, Sendable {
    public var a: Vec2
    public var b: Vec2
    public init(_ a: Vec2, _ b: Vec2) { self.a = a; self.b = b }

    /// Ray (origin o, direction d) against this segment. Returns the ray parameter t > 0.
    public func intersect(origin o: Vec2, direction d: Vec2) -> Double? {
        let e = b - a
        let denom = d.cross(e)
        if abs(denom) < 1e-12 { return nil }
        let w = a - o
        let t = w.cross(e) / denom
        let u = w.cross(d) / denom
        guard t > 1e-9, u >= 0, u <= 1 else { return nil }
        return t
    }

    public func distance(to p: Vec2) -> Double {
        let e = b - a
        let len2 = e.dot(e)
        if len2 < 1e-12 { return (p - a).length }
        let u = max(0, min(1, (p - a).dot(e) / len2))
        return (p - (a + e * u)).length
    }
}

/// Small deterministic random generator so levels and tests are repeatable.
public struct SplitMix64: RandomNumberGenerator, Sendable {
    private var state: UInt64
    public init(seed: UInt64) { state = seed }
    public mutating func next() -> UInt64 {
        state &+= 0x9E3779B97F4A7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9
        z = (z ^ (z >> 27)) &* 0x94D049BB133111EB
        return z ^ (z >> 31)
    }
}
