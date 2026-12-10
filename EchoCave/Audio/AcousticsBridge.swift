import EchoAcoustics
import EchoCaveGame
import Foundation

/// The only file that talks to the sonar physics package (EchoAcoustics).
/// Both modules define Vec2/Vec3, so every use here is module-qualified.
/// If the physics API changes, fix it here.
final class AcousticsBridge {
    let engine: EchoEngine
    let node: EchoAudioNode
    /// Called on the main queue after each ping is traced: event id and the moths it touched.
    var onPingTraced: ((Int, [String]) -> Void)?

    init(level: Level, walls: [LevelWall]) {
        engine = EchoEngine(map: Self.caveMap(level: level, walls: walls))
        node = EchoAudioNode(engine: engine)
        engine.onEchoInfo = { [weak self] info in
            let id = info.eventID
            let touched = info.touchedReflectors
            DispatchQueue.main.async { self?.onPingTraced?(id, touched) }
        }
    }

    // MARK: Conversions

    static func v2(_ v: EchoCaveGame.Vec2) -> EchoAcoustics.Vec2 { EchoAcoustics.Vec2(Float(v.x), Float(v.y)) }
    static func v3(_ v: EchoCaveGame.Vec3) -> EchoAcoustics.Vec3 { EchoAcoustics.Vec3(Float(v.x), Float(v.y), Float(v.z)) }

    static func material(_ s: Surface) -> Material {
        switch s {
        case .limestone: return .limestone
        case .wetRock: return .wetRock
        case .sand: return .sand
        case .mud: return .mud
        case .water: return .water
        case .moss: return .moss
        case .crystal: return .crystal
        }
    }

    static func caveMap(level: Level, walls: [LevelWall]) -> CaveMap {
        CaveMap(walls: walls.map { Wall(v2($0.segment.a), v2($0.segment.b), material: material($0.surface), id: $0.id) },
                ceilingHeight: Float(level.ceilingHeight),
                floor: material(level.floor),
                ceiling: material(level.ceiling))
    }

    // MARK: Calls used by the director

    func setListener(position: EchoCaveGame.Vec3, heading: Double, pitch: Double) {
        engine.setListener(position: Self.v3(position), yaw: Float(heading), pitch: Float(pitch))
    }

    func removeWall(id: String) { engine.removeWall(id: id) }

    @discardableResult
    func ping(origin: EchoCaveGame.Vec3, direction: EchoCaveGame.Vec3, strength: Double) -> Int {
        engine.ping(origin: Self.v3(origin), direction: Self.v3(direction.normalized), strength: Float(strength))
    }

    func oneShot(_ buffer: [Float], at p: EchoCaveGame.Vec3, gain: Double = 0.5) {
        _ = engine.playOneShot(buffer: buffer, at: Self.v3(p), gain: Float(gain))
    }

    func addMoth(id: String, at p: EchoCaveGame.Vec3, songHz: Double) {
        engine.addReflector(Reflector(id: id, position: Self.v3(p), radius: 0.08, material: .mothFur))
        engine.addEmitter(id: "song." + id, position: Self.v3(p), signal: .songMoth(pitch: Float(songHz)), gain: 0.12)
    }

    func moveMoth(id: String, to p: EchoCaveGame.Vec3, caught: Bool) {
        if !caught { engine.moveReflector(id: id, to: Self.v3(p)) }
        engine.moveEmitter(id: "song." + id, to: Self.v3(p))
    }

    /// A caught moth stops reflecting pings and sings louder while it follows the player.
    func mothCaught(id: String) {
        engine.removeReflector(id: id)
        engine.setEmitterGain(id: "song." + id, gain: 0.25)
    }

    func addLoop(id: String, _ samples: [Float], at p: EchoCaveGame.Vec3, gain: Double) {
        engine.addEmitter(id: id, position: Self.v3(p), signal: .loop(samples), gain: Float(gain))
    }

    func addDrip(id: String, at p: EchoCaveGame.Vec3) {
        engine.addEmitter(id: id, position: Self.v3(p), signal: .drip(rate: 0.4), gain: 0.25)
    }

    func moveEmitter(id: String, to p: EchoCaveGame.Vec3) { engine.moveEmitter(id: id, to: Self.v3(p)) }
    func removeEmitter(id: String) { engine.removeEmitter(id: id) }
    func setGain(id: String, _ gain: Double) { engine.setEmitterGain(id: id, gain: Float(gain)) }
}
