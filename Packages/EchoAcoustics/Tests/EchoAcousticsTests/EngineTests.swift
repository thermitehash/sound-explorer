import XCTest
@testable import EchoAcoustics

final class EngineTests: XCTestCase {
    func rms(_ x: ArraySlice<Float>) -> Float {
        var s: Float = 0
        for v in x { s += v * v }
        return (s / Float(max(x.count, 1))).squareRoot()
    }

    func testPingEchoArrivesFromTheRightSideAtTheRightTime() {
        // Ping east from 10 m in front of the east wall, then from 50 m away:
        // only the near case has a strong echo 2×10 m / c after the ping.
        func run(eastWallDistance: Float) -> (l: [Float], r: [Float], info: EchoInfo?) {
            let map = CaveMap.box(width: 50 + eastWallDistance, depth: 100, height: 6, walls: .limestone, floor: .moss, ceiling: .moss)
            let engine = EchoEngine(map: map, synchronous: true)
            engine.selfSoundGain = 0
            var info: EchoInfo?
            engine.onEchoInfo = { info = $0 }
            engine.setListener(position: Vec3(50, 50, 1.6), yaw: 0)   // facing north, east wall to the right
            engine.ping(origin: Vec3(50, 50, 1.6), direction: Vec3(1, 0, 0), strength: 1)
            let (l, r) = engine.render(frames: Int(engine.sampleRate) / 2)
            return (l, r, info)
        }
        let near = run(eastWallDistance: 10), far = run(eastWallDistance: 50)
        XCTAssertEqual(near.info?.nearestWallDistance ?? 0, 10, accuracy: 0.05)
        let c = Atmosphere().speedOfSound
        let echoAt = Int(20 / c * 48_000)
        let w = echoAt..<(echoAt + 800)
        let nearL = rms(near.l[w]), nearR = rms(near.r[w])
        let farLevel = rms(far.l[w]) + rms(far.r[w])
        XCTAssertGreaterThan(nearL + nearR, farLevel * 2, "the wall's echo should stand out at 2×10 m / c")
        XCTAssertGreaterThan(nearR, nearL * 1.5, "east wall is on the listener's right")
    }

    func testStrongerPingIsLouder() {
        let map = CaveMap.box(width: 20, depth: 20, height: 5)
        func energy(_ s: Float) -> Float {
            let e = EchoEngine(map: map, synchronous: true)
            e.outputGain = 0.1
            e.setListener(position: Vec3(10, 10, 1.6), yaw: 0)
            e.ping(origin: Vec3(10, 10, 1.6), direction: Vec3(0, 1, 0), strength: s)
            let (l, _) = e.render(frames: 48_000)
            return rms(l[...])
        }
        XCTAssertGreaterThan(energy(1), energy(0.2) * 3)
    }

    func testEmitterIsOccludedByWall() {
        // Same distance, one with a wall in between.
        let open = CaveMap.box(width: 30, depth: 30, height: 5, walls: .moss, floor: .moss, ceiling: .moss)
        var walls = open.walls
        walls.append(Wall(Vec2(5, 15), Vec2(25, 15)))
        let blocked = CaveMap(walls: walls, ceilingHeight: 5, floor: .moss, ceiling: .moss)
        func level(_ m: CaveMap) -> Float {
            let e = EchoEngine(map: m, synchronous: true)
            e.setListener(position: Vec3(15, 10, 1.6), yaw: 0)
            e.addEmitter(id: "moth", position: Vec3(15, 20, 1.6), signal: .rush(centre: 3000), gain: 0.2)
            _ = e.render(frames: 4800)
            let (l, r) = e.render(frames: 24_000)
            return rms(l[...]) + rms(r[...])
        }
        XCTAssertLessThan(level(blocked), level(open) * 0.5)
    }

    func testMovingEmitterKeepsSounding() {
        let e = EchoEngine(map: CaveMap.box(width: 30, depth: 30, height: 5), synchronous: true)
        e.setListener(position: Vec3(15, 15, 1.6), yaw: 0)
        e.addEmitter(id: "m", position: Vec3(5, 20, 1.6), signal: .songMoth(pitch: 2500), gain: 0.2)
        var total: Float = 0
        for i in 0..<20 {
            e.moveEmitter(id: "m", to: Vec3(5 + Float(i), 20, 1.6))
            let (l, r) = e.render(frames: 2400)
            for k in 0..<l.count {
                XCTAssertFalse(l[k].isNaN || r[k].isNaN)
                XCTAssertLessThanOrEqual(abs(l[k]), 1)
            }
            total += rms(l[...])
        }
        XCTAssertGreaterThan(total, 0)
        e.removeEmitter(id: "m")
        _ = e.render(frames: 512)
        XCTAssertEqual(e.activeVoiceCount, 0)
    }

    func testOneShotAndMapChange() {
        let e = EchoEngine(map: CaveMap.box(width: 10, depth: 10, height: 4), synchronous: true)
        var infos: [EchoInfo] = []
        e.onEchoInfo = { infos.append($0) }
        e.setListener(position: Vec3(5, 5, 1.6), yaw: 0)
        let thud = (0..<480).map { i in sin(Float(i) * 0.05) * expf(-Float(i) / 100) }
        e.playOneShot(buffer: thud, at: Vec3(5, 9.8, 0.5), gain: 0.5)
        let (l, _) = e.render(frames: 9600)
        XCTAssertGreaterThan(rms(l[...]), 0)
        XCTAssertEqual(infos.count, 1)
        var walls = e.currentMap.walls
        walls[0].id = "rubble"
        e.setMap(CaveMap(walls: walls, ceilingHeight: 4))
        e.removeWall(id: "rubble")
        XCTAssertEqual(e.currentMap.walls.count, 3)
    }
}
