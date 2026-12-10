import Foundation

/// Everything the game asks the app to do. The app turns these into sound, haptics and speech.
public enum GameEvent: Equatable, Sendable {
    case stageStarted(Stage)
    case stageCompleted(Stage)
    /// The game demonstrates a ping (wordless teaching). The app plays charge + release.
    case demoPing(strength: Double)
    case footstep(surface: Surface, position: Vec3)
    case bump(position: Vec3)
    case mothAppeared(id: String)
    case mothEnteredReach(id: String)
    case mothCaught(id: String)
    case sweepMissed
    /// A ping touched this moth; it answers with a short chirp.
    case mothAnswer(id: String)
    /// The player seems stuck: the target moth calls out louder.
    case hintCall(id: String)
    /// Still stuck: a calm spoken hint for this stage.
    case spokenHint(Stage)
    case gateOpened(tag: String)
    case batFlyby(from: Vec3, to: Vec3, duration: Double)
    case levelComplete
}

/// Per-frame input already converted to world terms.
public struct FrameInput: Sendable {
    /// Stick, x = right, y = forward, each -1...1.
    public var stick: Vec2
    /// Where the head faces (world heading). Movement follows this.
    public var headHeading: Double
    public var dt: Double
    public init(stick: Vec2, headHeading: Double, dt: Double) {
        self.stick = stick; self.headHeading = headHeading; self.dt = dt
    }
}

public struct MothState: Equatable, Sendable {
    public var spec: MothSpec
    public var position: Vec3
    public var velocity: Vec3
    public var caught = false
    public var inReach = false
    var orbitAngle: Double = 0
}

/// Tunable rules. Kept together so playtests can adjust them in one place.
public struct GameRules: Sendable {
    public var walkSpeed = 1.3            // m/s at full stick
    public var stickDeadZone = 0.2
    public var bodyRadius = 0.3           // m, for wall collisions
    public var stepLength = 0.65          // m between footsteps
    public var bumpCooldown = 0.7         // s
    public var reach = 1.2                // m, net reach in front of the player
    public var reachAngle = 0.7           // rad either side of the aim (about 40°)
    public var pitchTolerance = 0.6       // rad between aim pitch and moth elevation
    public var shoulderHeight = 1.35      // m, where the swing starts
    public var earHeight = 1.6            // m
    public var strongPing = 0.6           // strength needed to finish the first stage
    public var hintCallAfter = 25.0       // s stuck before the moth calls louder
    public var spokenHintAfter = 50.0     // s stuck before a spoken hint
    public var spokenHintRepeat = 60.0
    public var batInterval = 25.0...45.0  // s between bat flybys in chamber B
    public init() {}
}

/// Game state and progression. Pure logic, driven by the app at ~60 Hz.
public final class CaveGame {
    public let level: Level
    public var rules: GameRules
    public private(set) var stage: Stage = .firstPing
    public private(set) var position: Vec2
    public private(set) var moths: [String: MothState] = [:]
    public private(set) var openedTags: Set<String> = []
    public private(set) var time: Double = 0

    private var stageTime: Double = 0
    private var nextHintCall: Double
    private var nextSpokenHint: Double
    private var demoSchedule: [(at: Double, strength: Double)] = []
    private var walkedSinceStep: Double = 0
    private var bumpTimer: Double = 0
    private var batTimer: Double
    private var rng: SplitMix64

    public init(level: Level = .echoCave(), rules: GameRules = GameRules(), seed: UInt64 = 7) {
        self.level = level
        self.rules = rules
        self.position = level.start
        self.rng = SplitMix64(seed: seed)
        self.nextHintCall = rules.hintCallAfter
        self.nextSpokenHint = rules.spokenHintAfter
        self.batTimer = rules.batInterval.lowerBound
    }

    // MARK: Queries for the app

    /// Walls currently standing (rubble removed once the exit opens).
    public var activeWalls: [LevelWall] { level.walls.filter { $0.tag == nil || !openedTags.contains($0.tag!) } }

    public var listenerPosition: Vec3 { Vec3(position, z: rules.earHeight) }

    /// Moths that are out and not yet caught: these reflect pings.
    public var activeMoths: [MothState] {
        moths.values.filter { !$0.caught }.sorted { $0.spec.id < $1.spec.id }
    }

    public var caughtMoths: [MothState] {
        moths.values.filter { $0.caught }.sorted { $0.spec.id < $1.spec.id }
    }

    public func hasLineOfSight(_ a: Vec2, _ b: Vec2) -> Bool {
        let d = b - a
        let len = d.length
        if len < 1e-9 { return true }
        let dir = d * (1 / len)
        for w in activeWalls {
            if let t = w.segment.intersect(origin: a, direction: dir), t < len - 1e-6 { return false }
        }
        return true
    }

    // MARK: Flow

    public func start() -> [GameEvent] {
        var events: [GameEvent] = []
        enter(.firstPing, events: &events)
        return events
    }

    public func update(_ input: FrameInput) -> [GameEvent] {
        guard stage != .complete else { return [] }
        var events: [GameEvent] = []
        let dt = max(0, min(input.dt, 0.1))
        time += dt
        stageTime += dt
        bumpTimer = max(0, bumpTimer - dt)

        // Demonstrations scheduled by the current stage.
        while let first = demoSchedule.first, first.at <= stageTime {
            demoSchedule.removeFirst()
            events.append(.demoPing(strength: first.strength))
        }

        move(input, events: &events)
        updateMoths(dt: dt, headHeading: input.headHeading, events: &events)
        hints(events: &events)
        bats(dt: dt, events: &events)

        if stage == .exitCave, position.y > level.exitLineY {
            events.append(.stageCompleted(.exitCave))
            stage = .complete
            events.append(.levelComplete)
        }
        return events
    }

    /// Call when a ping is released. `touched` = ids of moths the ping's echoes reached.
    public func registerPing(strength: Double, touched: Set<String>) -> [GameEvent] {
        var events: [GameEvent] = []
        for id in touched.sorted() where moths[id]?.caught == false {
            events.append(.mothAnswer(id: id))
        }
        if stage == .firstPing, strength >= rules.strongPing {
            advance(events: &events)
        }
        return events
    }

    /// Call when the hand swings. Heading and pitch are where the hand points.
    public func sweep(heading: Double, pitch: Double) -> [GameEvent] {
        var events: [GameEvent] = []
        let shoulder = Vec3(position, z: rules.shoulderHeight)
        var best: (id: String, score: Double)?
        for m in activeMoths {
            let d = m.position - shoulder
            let horizontal = d.xy.length
            guard horizontal <= rules.reach else { continue }
            let dHeading = horizontal < 0.15 ? 0 : abs(wrapAngle(d.xy.heading - heading))
            let elevation = atan2(d.z, max(horizontal, 0.15))
            let dPitch = abs(elevation - pitch)
            guard dHeading <= rules.reachAngle, dPitch <= rules.pitchTolerance else { continue }
            let score = dHeading + dPitch
            if best == nil || score < best!.score { best = (m.spec.id, score) }
        }
        guard let hit = best else {
            events.append(.sweepMissed)
            return events
        }
        moths[hit.id]?.caught = true
        moths[hit.id]?.inReach = false
        events.append(.mothCaught(id: hit.id))
        if activeMoths.isEmpty, (stage.rawValue >= Stage.mothAhead.rawValue && stage < .exitCave) {
            advance(events: &events)
        } else {
            resetHintTimers()
        }
        return events
    }

    // MARK: Internals

    private func enter(_ s: Stage, events: inout [GameEvent]) {
        stage = s
        stageTime = 0
        resetHintTimers()
        demoSchedule = []
        events.append(.stageStarted(s))
        switch s {
        case .firstPing:
            // Wordless teaching: a soft ping, then a strong one. Then the player copies.
            demoSchedule = [(1.5, 0.3), (5.0, 1.0)]
        case .exitCave:
            openedTags.insert(level.gateTag)
            events.append(.gateOpened(tag: level.gateTag))
        default:
            break
        }
        for spec in level.moths[s] ?? [] {
            var m = MothState(spec: spec, position: spec.position, velocity: .zero)
            if case let .orbit(center, _, _) = spec.motion {
                m.orbitAngle = (spec.position.xy - center).heading
            }
            moths[spec.id] = m
            events.append(.mothAppeared(id: spec.id))
        }
    }

    private func advance(events: inout [GameEvent]) {
        let old = stage
        events.append(.stageCompleted(old))
        guard let next = Stage(rawValue: old.rawValue + 1) else { return }
        enter(next, events: &events)
    }

    private func resetHintTimers() {
        nextHintCall = stageTime + rules.hintCallAfter
        nextSpokenHint = stageTime + rules.spokenHintAfter
    }

    private func move(_ input: FrameInput, events: inout [GameEvent]) {
        var stick = input.stick
        let mag = stick.length
        if mag < rules.stickDeadZone { return }
        if mag > 1 { stick = stick * (1 / mag) }
        let forward = Vec2.heading(input.headHeading)
        let right = Vec2.heading(input.headHeading + .pi / 2)
        let delta = (forward * stick.y + right * stick.x) * (rules.walkSpeed * input.dt)
        let candidates = [delta, Vec2(delta.x, 0), Vec2(0, delta.y)]
        for c in candidates where c.length > 1e-6 {
            let next = position + c
            if canStand(at: next) && hasLineOfSight(position, next) {
                position = next
                walkedSinceStep += c.length
                if walkedSinceStep >= rules.stepLength {
                    walkedSinceStep = 0
                    events.append(.footstep(surface: level.surface(at: position), position: Vec3(position, z: 0)))
                }
                return
            }
        }
        if bumpTimer <= 0 {
            bumpTimer = rules.bumpCooldown
            let ahead = position + delta.normalized * rules.bodyRadius
            events.append(.bump(position: Vec3(ahead, z: 1.0)))
        }
    }

    private func canStand(at p: Vec2) -> Bool {
        activeWalls.allSatisfy { $0.segment.distance(to: p) >= rules.bodyRadius }
    }

    private func updateMoths(dt: Double, headHeading: Double, events: inout [GameEvent]) {
        let ids = moths.keys.sorted()
        for id in ids {
            guard var m = moths[id] else { continue }
            if m.caught {
                // Caught moths circle the player's head and sing.
                let idx = Double(caughtMoths.firstIndex { $0.spec.id == id } ?? 0)
                let a = time * 0.6 + idx * 1.1
                let newPos = Vec3(position + Vec2.heading(a) * 0.7, z: 1.9 + 0.1 * sin(time + idx))
                m.velocity = (newPos - m.position) * (1 / max(dt, 1e-3))
                m.position = newPos
            } else if case let .orbit(center, radius, speed) = m.spec.motion {
                m.orbitAngle += speed / radius * dt
                let newPos = Vec3(center + Vec2.heading(m.orbitAngle) * radius,
                                  z: m.spec.position.z + 0.25 * sin(time * 1.3))
                m.velocity = (newPos - m.position) * (1 / max(dt, 1e-3))
                m.position = newPos
            }
            if !m.caught {
                let d = m.position.xy - position
                let near = d.length <= rules.reach && abs(wrapAngle(d.heading - headHeading)) <= 1.4
                if near && !m.inReach { events.append(.mothEnteredReach(id: id)) }
                m.inReach = near
            }
            moths[id] = m
        }
    }

    private func hints(events: inout [GameEvent]) {
        guard stage != .complete else { return }
        if stageTime >= nextHintCall {
            nextHintCall = stageTime + rules.hintCallAfter
            if let target = activeMoths.min(by: { ($0.position.xy - position).length < ($1.position.xy - position).length }) {
                events.append(.hintCall(id: target.spec.id))
            } else if stage == .firstPing {
                events.append(.demoPing(strength: 1.0))
            }
        }
        if stageTime >= nextSpokenHint {
            nextSpokenHint = stageTime + rules.spokenHintRepeat
            events.append(.spokenHint(stage))
        }
    }

    private func bats(dt: Double, events: inout [GameEvent]) {
        guard position.y > 8.2 else { return }   // chamber B only
        batTimer -= dt
        guard batTimer <= 0 else { return }
        batTimer = Double.random(in: rules.batInterval, using: &rng)
        let fromWest = Bool.random(using: &rng)
        let y1 = Double.random(in: 9...17, using: &rng)
        let y2 = Double.random(in: 9...17, using: &rng)
        let z = Double.random(in: 3.2...4.6, using: &rng)
        let a = Vec3(fromWest ? -0.5 : 11.5, y1, z)
        let b = Vec3(fromWest ? 11.5 : -0.5, y2, z)
        events.append(.batFlyby(from: a, to: b, duration: (b - a).length / 7.0))
    }
}
