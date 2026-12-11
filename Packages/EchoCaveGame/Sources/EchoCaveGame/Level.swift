import Foundation

/// Surface materials. Names match the acoustics engine's materials so the bridge can map them 1:1.
public enum Surface: String, CaseIterable, Sendable {
    case limestone, wetRock, sand, mud, water, moss, crystal
}

public struct LevelWall: Equatable, Sendable {
    public var id: String
    public var segment: Segment
    public var surface: Surface
    /// Walls with a tag can be removed during play (for example the rubble that blocks the exit).
    public var tag: String?
    public init(id: String, _ a: Vec2, _ b: Vec2, _ surface: Surface, tag: String? = nil) {
        self.id = id
        self.segment = Segment(a, b)
        self.surface = surface
        self.tag = tag
    }
}

/// A floor area with its own surface, used for footstep sounds (e.g. a shallow pool).
public struct FloorPatch: Equatable, Sendable {
    public var center: Vec2
    public var radius: Double
    public var surface: Surface
}

/// Where a moth lives and how it moves.
public struct MothSpec: Equatable, Sendable {
    public enum Motion: Equatable, Sendable {
        case still
        /// Circles `center` at `radius` metres, `speed` metres per second.
        case orbit(center: Vec2, radius: Double, speed: Double)
    }
    public var id: String
    public var position: Vec3
    public var motion: Motion
    /// The moth's song pitch in Hz. Each moth gets one note of a pentatonic chord.
    public var songHz: Double
}

/// Fixed ambient sound sources placed in the level.
public struct AmbientSpec: Equatable, Sendable {
    public enum Kind: String, Sendable { case drip, wind }
    public var id: String
    public var kind: Kind
    public var position: Vec3
    /// Present only after this stage starts (nil = always).
    public var fromStage: Stage?
}

public enum Stage: Int, CaseIterable, Comparable, Sendable {
    case firstPing, mothAhead, mothSide, findGap, highLow, finale, exitCave, complete
    public static func < (a: Stage, b: Stage) -> Bool { a.rawValue < b.rawValue }
}

/// Static description of the prototype level.
public struct Level: Sendable {
    public var walls: [LevelWall]
    public var floor: Surface
    public var ceiling: Surface
    public var ceilingHeight: Double
    public var patches: [FloorPatch]
    public var start: Vec2
    public var startHeading: Double
    /// Moths introduced in each stage.
    public var moths: [Stage: [MothSpec]]
    public var ambient: [AmbientSpec]
    /// Reaching beyond this y coordinate after the exit opens finishes the level.
    public var exitLineY: Double
    public var gateTag: String

    public func surface(at p: Vec2) -> Surface {
        patches.first { ($0.center - p).length <= $0.radius }?.surface ?? floor
    }
}

public extension Level {
    /// Echo Cave, first level. Two chambers joined by a short passage, with a rubble-blocked exit.
    ///
    ///          exit passage (x 2.0–3.2, y 18–21), rubble at y = 18 until the finale
    ///   y=18 ┌──────────┤  ├───────────────────┐
    ///        │  Chamber B (wet rock, pool, pillar)│
    ///   y=8  └───────────────┤  ├──────────────┘
    ///                    passage x 5.0–6.5
    ///   y=6       ┌──────────┤  ├───┐
    ///             │ Chamber A       │
    ///   y=0       └─────────────────┘  start (4, 1.5) facing north
    static func echoCave() -> Level {
        var w: [LevelWall] = []
        func wall(_ id: String, _ a: (Double, Double), _ b: (Double, Double), _ s: Surface, tag: String? = nil) {
            w.append(LevelWall(id: id, Vec2(a.0, a.1), Vec2(b.0, b.1), s, tag: tag))
        }
        // Chamber A (x 0–8, y 0–6): dry limestone, opening in the north wall at x 5.0–6.5.
        wall("A.south", (0, 0), (8, 0), .limestone)
        wall("A.east", (8, 0), (8, 6), .limestone)
        wall("A.west", (0, 6), (0, 0), .limestone)
        wall("A.northW", (0, 6), (5, 6), .limestone)
        wall("A.northE", (6.5, 6), (8, 6), .limestone)
        // Passage (y 6–8).
        wall("P.west", (5, 6), (5, 8), .limestone)
        wall("P.east", (6.5, 6), (6.5, 8), .limestone)
        // Chamber B (x -1–12, y 8–18): wet rock, moss on the east wall.
        wall("B.southW", (-1, 8), (5, 8), .wetRock)
        wall("B.southE", (6.5, 8), (12, 8), .wetRock)
        wall("B.east", (12, 8), (12, 18), .moss)
        wall("B.northE", (12, 18), (3.2, 18), .wetRock)
        wall("B.northW", (2, 18), (-1, 18), .wetRock)
        wall("B.west", (-1, 18), (-1, 8), .wetRock)
        // Crystal pillar in chamber B: a bright, hard echo target.
        wall("pillar.s", (7, 12), (8, 12), .crystal)
        wall("pillar.e", (8, 12), (8, 13), .crystal)
        wall("pillar.n", (8, 13), (7, 13), .crystal)
        wall("pillar.w", (7, 13), (7, 12), .crystal)
        // Rubble blocking the exit until the finale.
        wall("gate", (2, 18), (3.2, 18), .sand, tag: "gate")
        // Exit passage.
        wall("X.west", (2, 18), (2, 21), .limestone)
        wall("X.east", (3.2, 18), (3.2, 21), .limestone)
        wall("X.end", (2, 21), (3.2, 21), .limestone)

        let moths: [Stage: [MothSpec]] = [
            .mothAhead: [MothSpec(id: "m1", position: Vec3(4, 4.6, 1.45), motion: .still, songHz: 392)],
            .mothSide: [MothSpec(id: "m2", position: Vec3(1.2, 3.0, 1.4), motion: .still, songHz: 440)],
            .findGap: [MothSpec(id: "m3", position: Vec3(5.75, 10.5, 1.6), motion: .still, songHz: 523.25)],
            .highLow: [
                MothSpec(id: "m4", position: Vec3(10.0, 10.5, 2.5), motion: .still, songHz: 587.33),
                MothSpec(id: "m5", position: Vec3(1.2, 15.5, 0.35), motion: .still, songHz: 659.25),
            ],
            .finale: [MothSpec(id: "m6", position: Vec3(9.9, 12.5, 1.5),
                               motion: .orbit(center: Vec2(7.5, 12.5), radius: 2.4, speed: 0.65),
                               songHz: 783.99)],
        ]
        let ambient = [
            AmbientSpec(id: "drip.A", kind: .drip, position: Vec3(7.2, 5.3, 3.8), fromStage: nil),
            AmbientSpec(id: "drip.B", kind: .drip, position: Vec3(3.0, 12.0, 4.5), fromStage: nil),
            AmbientSpec(id: "wind.exit", kind: .wind, position: Vec3(2.6, 20.5, 1.6), fromStage: .exitCave),
        ]
        return Level(walls: w, floor: .sand, ceiling: .limestone, ceilingHeight: 5,
                     patches: [FloorPatch(center: Vec2(3, 12), radius: 1.5, surface: .water),
                               FloorPatch(center: Vec2(5.75, 7), radius: 1.2, surface: .limestone)],
                     start: Vec2(4, 1.5), startHeading: 0,
                     moths: moths, ambient: ambient, exitLineY: 19.3, gateTag: "gate")
    }
}
