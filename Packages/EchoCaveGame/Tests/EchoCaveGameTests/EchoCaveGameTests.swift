import XCTest
@testable import EchoCaveGame

final class GeometryTests: XCTestCase {
    func testHeadingConvention() {
        XCTAssertEqual(Vec2.heading(0).y, 1, accuracy: 1e-9)          // north
        XCTAssertEqual(Vec2.heading(.pi / 2).x, 1, accuracy: 1e-9)   // east = clockwise
        XCTAssertEqual(Vec2(1, 0).heading, .pi / 2, accuracy: 1e-9)
    }

    func testRaySegment() {
        let s = Segment(Vec2(-1, 2), Vec2(1, 2))
        XCTAssertEqual(s.intersect(origin: .zero, direction: Vec2(0, 1))!, 2, accuracy: 1e-9)
        XCTAssertNil(s.intersect(origin: .zero, direction: Vec2(0, -1)))
        XCTAssertEqual(s.distance(to: Vec2(0, 0)), 2, accuracy: 1e-9)
    }

    func testWrap() {
        XCTAssertEqual(wrapAngle(3 * .pi / 2), -.pi / 2, accuracy: 1e-9)
    }
}

final class GameTests: XCTestCase {
    private func step(_ g: CaveGame, stick: Vec2 = .zero, heading: Double = 0, seconds: Double) -> [GameEvent] {
        var all: [GameEvent] = []
        var t = 0.0
        while t < seconds { all += g.update(FrameInput(stick: stick, headHeading: heading, dt: 1.0 / 60)); t += 1.0 / 60 }
        return all
    }

    func testFirstStageNeedsStrongPing() {
        let g = CaveGame()
        let e = g.start()
        XCTAssertEqual(e.first, .stageStarted(.firstPing))
        let demos = step(g, seconds: 6).filter { if case .demoPing = $0 { return true } else { return false } }
        XCTAssertEqual(demos.count, 2)
        _ = g.registerPing(strength: 0.3, touched: [])
        XCTAssertEqual(g.stage, .firstPing)
        let ev = g.registerPing(strength: 0.9, touched: [])
        XCTAssertTrue(ev.contains(.stageStarted(.mothAhead)))
        XCTAssertTrue(ev.contains(.mothAppeared(id: "m1")))
    }

    func testWalkUpAndCatchMoth() {
        let g = CaveGame()
        _ = g.start()
        _ = g.registerPing(strength: 1, touched: [])
        let ev = step(g, stick: Vec2(0, 1), seconds: 2.0)   // ~2.6 m north
        XCTAssertTrue(ev.contains { if case .footstep = $0 { return true } else { return false } })
        XCTAssertTrue(ev.contains(.mothEnteredReach(id: "m1")))
        XCTAssertEqual(g.sweep(heading: .pi, pitch: 0), [.sweepMissed])       // facing away
        let caught = g.sweep(heading: 0, pitch: 0)
        XCTAssertTrue(caught.contains(.mothCaught(id: "m1")))
        XCTAssertEqual(g.stage, .mothSide)
    }

    func testWallsBlockAndBump() {
        let g = CaveGame()
        _ = g.start()
        let ev = step(g, stick: Vec2(0, -1), seconds: 3)    // walk south into the wall
        XCTAssertTrue(ev.contains { if case .bump = $0 { return true } else { return false } })
        XCTAssertGreaterThanOrEqual(g.position.y, 0.3 - 1e-6)
    }

    func testHighMothNeedsRaisedAim() {
        let g = CaveGame()
        _ = g.start()
        _ = g.registerPing(strength: 1, touched: [])
        XCTAssertEqual(g.stage, .mothAhead)
        // Not testing travel here: just the pitch rule against a moth spec.
        let shoulder = 1.35, z = 2.5, d = 1.0
        let elevation = atan2(z - shoulder, d)
        XCTAssertGreaterThan(elevation, g.rules.pitchTolerance)   // level aim alone would miss
    }

    func testSpokenHintAfterBeingStuck() {
        let g = CaveGame()
        _ = g.start()
        let ev = step(g, seconds: 52)
        XCTAssertTrue(ev.contains(.spokenHint(.firstPing)))
    }
}

final class InputTests: XCTestCase {
    func testCalibrationLearnsSign() {
        var c = HeadingCalibration()
        c.align(raw: 1.0)
        // This sensor counts counter-clockwise: a right turn lowers the raw angle.
        XCTAssertTrue(c.learnSign(rawBefore: 1.0, rawAfter: 1.0 - .pi / 2))
        XCTAssertEqual(c.sign, -1)
        c.align(raw: 1.0 - .pi / 2)
        XCTAssertEqual(c.heading(raw: 1.0 - .pi / 2 - 0.3), 0.3, accuracy: 1e-9)
        XCTAssertFalse(c.learnSign(rawBefore: 0, rawAfter: 0.2))
    }

    func testChargeCurve() {
        var m = ChargeMeter()
        m.begin()
        XCTAssertEqual(m.strength, 0.15, accuracy: 1e-9)
        m.hold(dt: 5)
        XCTAssertEqual(m.tick, 4)
        XCTAssertEqual(m.release(), 1, accuracy: 1e-9)
    }

    func testSwingRefractory() {
        var s = SwingDetector()
        XCTAssertTrue(s.feed(angularSpeed: 8, userAccel: 0, time: 1))
        XCTAssertFalse(s.feed(angularSpeed: 8, userAccel: 0, time: 1.2))
        XCTAssertTrue(s.feed(angularSpeed: 8, userAccel: 0, time: 1.7))
    }

    func testOrientationFilterYaw() {
        var f = OrientationFilter()
        // Rotate +90°/s about z for 1 s with the device lying flat (gravity up = +z).
        for _ in 0..<100 { f.update(gyro: Vec3(0, 0, .pi / 2), accel: Vec3(0, 0, 1), dt: 0.01) }
        let aim = f.aim(axis: Vec3(0, 1, 0))
        XCTAssertEqual(aim.azimuth, .pi, accuracy: 0.05)   // y axis (90°) turned +90° ccw
    }

    func testJoyCon2Parse() {
        var r = [UInt8](repeating: 0, count: 0x3C)
        r[0x03] = 0x00; r[0x04] = 0x08            // bit 11 = A
        r[0x0D] = 0x00; r[0x0E] = 0x08; r[0x0F] = 0x80  // x = 0x800, y = 0x800 → centred
        r[0x30] = 0x00; r[0x31] = 0x10            // accel x = 4096 = 1 g
        let p = JoyCon2.parse(r)!
        XCTAssertTrue(p.buttons.contains(.a))
        XCTAssertEqual(p.stick.x, 0, accuracy: 1e-9)
        XCTAssertEqual(p.stick.y, 0, accuracy: 1e-9)
        XCTAssertEqual(p.accelG.x, 1, accuracy: 1e-9)
        XCTAssertNil(JoyCon2.parse([1, 2, 3]))
    }
}
