import Foundation

/// A vertical wall: the segment a→b on the floor plan, extruded from the floor
/// (z = 0) up to `height`.
public struct Wall: Sendable {
    /// Optional name, so a wall can be removed later (a rubble wall that collapses).
    public var id: String?
    public var a: Vec2
    public var b: Vec2
    public var height: Float
    public var material: Material

    public init(_ a: Vec2, _ b: Vec2, height: Float = .infinity, material: Material = .limestone, id: String? = nil) {
        self.a = a; self.b = b; self.height = height; self.material = material; self.id = id
    }
}

/// A small object the ping can bounce off, modelled as a sphere.
public struct Reflector: Sendable {
    public var id: String
    public var position: Vec3
    public var radius: Float
    public var material: Material

    public init(id: String, position: Vec3, radius: Float, material: Material = .limestone) {
        self.id = id; self.position = position; self.radius = radius; self.material = material
    }
}

/// The cave's geometry in 2.5D: a floor plan of walls, a flat floor at z = 0
/// and a flat ceiling at `ceilingHeight`. Units are metres; x = east, y = north, z = up.
public struct CaveMap: Sendable {
    public let walls: [Wall]
    public let ceilingHeight: Float
    public let floor: Material
    public let ceiling: Material

    public init(walls: [Wall], ceilingHeight: Float = 4, floor: Material = .sand, ceiling: Material = .limestone) {
        self.walls = walls
        self.ceilingHeight = ceilingHeight
        self.floor = floor
        self.ceiling = ceiling
        surfaces = CaveMap.buildSurfaces(walls: walls, ceilingHeight: ceilingHeight, floor: floor, ceiling: ceiling)
    }

    /// Every reflecting plane: walls first (same indices as `walls`), then floor, then ceiling.
    public private(set) var surfaces: [AcousticSurface]
    public var floorIndex: Int { walls.count }
    public var ceilingIndex: Int { walls.count + 1 }

    /// A closed rectangular room, handy for tests and quick setups.
    public static func box(width: Float, depth: Float, height: Float, origin: Vec2 = .zero,
                           walls material: Material = .limestone, floor: Material = .sand, ceiling: Material = .limestone) -> CaveMap {
        let p0 = origin, p1 = origin + Vec2(width, 0), p2 = origin + Vec2(width, depth), p3 = origin + Vec2(0, depth)
        return CaveMap(walls: [Wall(p0, p1, material: material), Wall(p1, p2, material: material),
                               Wall(p2, p3, material: material), Wall(p3, p0, material: material)],
                       ceilingHeight: height, floor: floor, ceiling: ceiling)
    }

    /// Plan area and volume of the space, estimated from the wall polygon(s)
    /// with the shoelace formula. Used for Sabine reverberation estimates.
    public var approximateFloorArea: Float {
        var a: Float = 0
        for w in walls { a += cross2(w.a, w.b) }
        return abs(a) / 2
    }

    static func buildSurfaces(walls: [Wall], ceilingHeight: Float, floor: Material, ceiling: Material) -> [AcousticSurface] {
        var s: [AcousticSurface] = []
        for (i, w) in walls.enumerated() {
            let d = w.b - w.a
            let len = length2(d)
            let n2 = len > 0 ? Vec2(-d.y, d.x) / len : Vec2(1, 0)
            s.append(AcousticSurface(index: i, kind: .wall, normal: Vec3(n2.x, n2.y, 0), offset: dot2(n2, w.a),
                             a: w.a, b: w.b, zMax: min(w.height, ceilingHeight), material: w.material))
        }
        s.append(AcousticSurface(index: walls.count, kind: .floor, normal: Vec3(0, 0, 1), offset: 0,
                         a: .zero, b: .zero, zMax: 0, material: floor))
        s.append(AcousticSurface(index: walls.count + 1, kind: .ceiling, normal: Vec3(0, 0, -1), offset: -ceilingHeight,
                         a: .zero, b: .zero, zMax: ceilingHeight, material: ceiling))
        return s
    }
}

/// One reflecting plane, precomputed for tracing.
public struct AcousticSurface: Sendable {
    public enum Kind: Sendable { case wall, floor, ceiling }
    public let index: Int
    public let kind: Kind
    /// Unit normal and plane offset: points p on the plane satisfy dot(normal, p) == offset.
    public let normal: Vec3
    public let offset: Float
    let a: Vec2
    let b: Vec2
    let zMax: Float
    public let material: Material

    /// Mirror a point in this plane (image-source construction).
    public func mirror(_ p: Vec3) -> Vec3 {
        p - 2 * (dot(normal, p) - offset) * normal
    }

    /// Where the segment p→q crosses this surface, as a fraction t in (0,1)
    /// along it, or nil if it does not cross inside the surface's bounds.
    public func intersect(_ p: Vec3, _ q: Vec3, epsilon: Float = 1e-4) -> Float? {
        let dp = dot(normal, p) - offset
        let dq = dot(normal, q) - offset
        if (dp > 0) == (dq > 0) || dp == dq { return nil }
        let t = dp / (dp - dq)
        if t <= epsilon || t >= 1 - epsilon { return nil }
        let hit = p + (q - p) * t
        return contains(hit) ? t : nil
    }

    /// Whether a point on the plane lies within the surface's extent.
    public func contains(_ hit: Vec3) -> Bool {
        switch kind {
        case .floor, .ceiling:
            return true  // floor and ceiling span the whole cave
        case .wall:
            if hit.z < -1e-3 || hit.z > zMax + 1e-3 { return false }
            let d = b - a
            let len2 = dot2(d, d)
            if len2 == 0 { return false }
            let u = dot2(xy(hit) - a, d) / len2
            return u >= -1e-4 && u <= 1 + 1e-4
        }
    }
}

extension CaveMap {
    /// True if nothing solid lies on the straight line between p and q.
    /// Surfaces listed in `ignoring` (the ones the path reflects off at its
    /// ends) are skipped.
    public func isVisible(_ p: Vec3, _ q: Vec3, ignoring: (Int, Int) = (-1, -1)) -> Bool {
        if p.z < 0 || q.z < 0 || p.z > ceilingHeight || q.z > ceilingHeight { return false }
        for s in surfaces where s.kind == .wall && s.index != ignoring.0 && s.index != ignoring.1 {
            if s.intersect(p, q) != nil { return false }
        }
        return true
    }

    /// First surface hit by a ray, as (surface index, distance).
    public func firstHit(origin: Vec3, direction: Vec3, maxDistance: Float, ignoring: Int = -1) -> (Int, Float)? {
        let end = origin + direction * maxDistance
        var best: (Int, Float)? = nil
        for s in surfaces where s.index != ignoring {
            if let t = s.intersect(origin, end, epsilon: 1e-6) {
                let d = t * maxDistance
                if best == nil || d < best!.1 { best = (s.index, d) }
            }
        }
        return best
    }

    /// Vertical edges (wall end points) that sound can bend around.
    var diffractionEdges: [Vec2] {
        var pts: [Vec2] = []
        for w in walls {
            for p in [w.a, w.b] where !pts.contains(where: { length2($0 - p) < 0.05 }) { pts.append(p) }
        }
        return pts
    }
}
