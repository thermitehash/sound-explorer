import XCTest
@testable import EchoAcoustics

final class PhysicsTests: XCTestCase {
    func testSpeedOfSound() {
        let a = Atmosphere(temperatureC: 20, relativeHumidity: 0)
        XCTAssertEqual(a.speedOfSound, 343.2, accuracy: 0.5)
        // Warmer air is faster.
        XCTAssertGreaterThan(Atmosphere(temperatureC: 30).speedOfSound, Atmosphere(temperatureC: 0).speedOfSound)
    }

    func testISO9613AirAbsorption() {
        // ISO 9613 table values at 20 °C, 70 % RH: 1.1 dB/km at 250 Hz, 5.0 at 1 kHz, 22.9 at 4 kHz.
        let f250 = Atmosphere.absorptionDBPerMetre(frequency: 250, temperatureC: 20, relativeHumidity: 70) * 1000
        let f1k = Atmosphere.absorptionDBPerMetre(frequency: 1000, temperatureC: 20, relativeHumidity: 70) * 1000
        let f4k = Atmosphere.absorptionDBPerMetre(frequency: 4000, temperatureC: 20, relativeHumidity: 70) * 1000
        XCTAssertEqual(f250, 1.1, accuracy: 0.2)
        XCTAssertEqual(f1k, 5.0, accuracy: 0.3)
        XCTAssertEqual(f4k, 22.9, accuracy: 1)
    }

    func testDirectAndWallEchoTiming() {
        // Listener 5 m from a single wall: the echo of a sound at the ear comes back after 10 m.
        let map = CaveMap(walls: [Wall(Vec2(-50, 10), Vec2(50, 10))], ceilingHeight: 100, floor: .moss, ceiling: .moss)
        let tracer = AcousticTracer(map: map, maxOrder: 1)
        let ear = Vec3(0, 5, 50)
        let paths = tracer.specularPaths(source: ear + Vec3(0, 0.01, 0), listener: ear, maxDistance: 300)
        let wall = paths.first { $0.surfaces == [0] }
        XCTAssertNotNil(wall)
        XCTAssertEqual(wall!.pathLength, 10, accuracy: 0.02)
        XCTAssertEqual(wall!.delay, 10 / tracer.atmosphere.speedOfSound, accuracy: 1e-4)
        // Arrives from the north (the wall).
        XCTAssertGreaterThan(wall!.direction.y, 0.99)
        // Inverse distance and wall loss: much quieter than 1/10 only by the limestone's reflection.
        XCTAssertEqual(wall!.gain.low, 0.1 * Material.limestone.specularAmplitude.low, accuracy: 0.003)
    }

    func testWallBlocksAndGapLetsThrough() {
        let map = CaveMap(walls: [Wall(Vec2(-10, 0), Vec2(-1, 0)), Wall(Vec2(1, 0), Vec2(10, 0))], ceilingHeight: 5)
        XCTAssertTrue(map.isVisible(Vec3(0, -3, 1.5), Vec3(0, 3, 1.5)))      // through the gap
        XCTAssertFalse(map.isVisible(Vec3(-5, -3, 1.5), Vec3(-5, 3, 1.5)))   // through the wall
    }

    func testDiffractionIsQuieterAndDuller() {
        // A wall between source and listener; sound bends around its end.
        let map = CaveMap(walls: [Wall(Vec2(-20, 0), Vec2(2, 0))], ceilingHeight: 5)
        let tracer = AcousticTracer(map: map)
        let src = Vec3(0, -4, 1.5), ear = Vec3(0, 4, 1.5)
        XCTAssertTrue(tracer.specularPaths(source: src, listener: ear, maxDistance: 100, order: 0).isEmpty)
        let d = tracer.diffractedPaths(source: src, listener: ear, maxDistance: 100)
        XCTAssertFalse(d.isEmpty)
        let a = d[0]
        XCTAssertGreaterThan(a.pathLength, 8)
        // Highs are lost more than lows when bending round an edge.
        XCTAssertLessThan(a.gain.high, a.gain.low)
        XCTAssertLessThan(a.gain.low, 1 / a.pathLength)
    }

    func testImageSourceCountInBox() {
        // In a box, first-order: 6 surfaces; all should be valid for a central source/listener.
        let map = CaveMap.box(width: 10, depth: 8, height: 4)
        let tracer = AcousticTracer(map: map, maxOrder: 1)
        let p = tracer.specularPaths(source: Vec3(4, 3, 1.5), listener: Vec3(6, 5, 1.7), maxDistance: 1000, minGain: 0)
        XCTAssertEqual(p.filter { $0.surfaces.count == 1 }.count, 6)
        XCTAssertEqual(p.filter { $0.kind == .direct }.count, 1)
        // Second order adds more; all delays positive and increasing with path length.
        let p2 = AcousticTracer(map: map, maxOrder: 2).specularPaths(source: Vec3(4, 3, 1.5), listener: Vec3(6, 5, 1.7), maxDistance: 1000, minGain: 0)
        XCTAssertGreaterThan(p2.count, 7 + 10)
        for a in p2 { XCTAssertEqual(a.delay * AcousticTracer(map: map).c, a.pathLength, accuracy: 1e-3) }
    }

    func testBeamDirectivity() {
        let beam = Directivity.sonarBeam(axis: Vec3(0, 1, 0))
        let ahead = beam.gain(toward: Vec3(0, 1, 0))
        let side = beam.gain(toward: Vec3(1, 0, 0))
        let behind = beam.gain(toward: Vec3(0, -1, 0))
        XCTAssertEqual(ahead.high, 1, accuracy: 1e-5)
        XCTAssertLessThan(side.high, side.low)           // tighter beam in the highs
        XCTAssertLessThan(behind.mid, 0.01)
    }

    func testMothScattersHighsNotLows() {
        let tracer = AcousticTracer(map: CaveMap(walls: []), reflectors: [])
        let s = tracer.crossSection(of: Reflector(id: "m", position: .zero, radius: 0.03, material: .mothFur))
        XCTAssertLessThan(s.low, s.high * 0.01)
    }

    func testReflectorEchoFound() {
        let map = CaveMap.box(width: 30, depth: 30, height: 6, walls: .moss, floor: .moss, ceiling: .moss)
        let moth = Reflector(id: "moth", position: Vec3(15, 20, 1.6), radius: 0.05, material: .mothFur)
        let tracer = AcousticTracer(map: map, reflectors: [moth])
        let ear = Vec3(15, 10, 1.6)
        let ahead = tracer.reflectorEchoes(source: ear, listener: ear, directivity: .sonarBeam(axis: Vec3(0, 1, 0)), maxDistance: 100, minGain: 0)
        let direct = ahead.first { $0.surfaces.isEmpty }!
        XCTAssertEqual(direct.pathLength, 20, accuracy: 0.01)
        // Pointing away makes the moth's echo much weaker.
        let away = tracer.reflectorEchoes(source: ear, listener: ear, directivity: .sonarBeam(axis: Vec3(0, -1, 0)), maxDistance: 100, minGain: 0)
        XCTAssertLessThan(away.first { $0.surfaces.isEmpty }!.gain.high, direct.gain.high * 0.01)
    }

    func testRayTracedReverbMatchesEyring() {
        // Closed concrete-like box: traced RT60 should be close to Eyring's formula.
        let w: Float = 10, d: Float = 8, h: Float = 4
        let mat = Material(name: "test", absorption: BandGains(all: 0.1), scattering: 0.5)
        let map = CaveMap.box(width: w, depth: d, height: h, walls: mat, floor: mat, ceiling: mat)
        let atm = Atmosphere(temperatureC: 20, relativeHumidity: 50)
        let tracer = AcousticTracer(map: map, atmosphere: atm)
        let field = tracer.lateField(source: Vec3(3, 3, 1.5), listener: Vec3(7, 5, 1.6), rayCount: 3000, duration: 2.5, maxBounces: 200)
        let traced = field.reverbTime(band: 1)!
        let theory = AcousticTracer.eyringRT60(volume: w * d * h, surfaceArea: 2 * (w * d + w * h + d * h),
                                               meanAbsorption: BandGains(all: 0.1), airDBPerMetre: atm.absorptionPerMetre,
                                               speedOfSound: atm.speedOfSound).mid
        XCTAssertEqual(traced, theory, accuracy: theory * 0.25, "traced \(traced) s vs Eyring \(theory) s")
    }

    func testPingChargeCurve() {
        var c = PingCharge()
        c.begin(at: 10)
        XCTAssertEqual(c.strength(at: 10), c.minimumStrength, accuracy: 1e-6)
        XCTAssertLessThan(c.strength(at: 10.3), c.strength(at: 10.6))
        XCTAssertEqual(c.release(at: 15)!, 1, accuracy: 1e-6)          // capped
        XCTAssertNil(c.release(at: 16))                                  // nothing held
        XCTAssertGreaterThan(PingSignal.audibleRange(strength: 1), PingSignal.audibleRange(strength: 0.1) * 10)
        XCTAssertGreaterThan(PingSignal.waveform(strength: 1, sampleRate: 48_000).count,
                             PingSignal.waveform(strength: 0, sampleRate: 48_000).count)
    }

    func testHeadRelativeDirections() {
        let pose = HeadPose(position: .zero, yaw: .pi / 2)  // facing east
        let east = pose.headRelative(Vec3(1, 0, 0))
        XCTAssertEqual(east.azimuth, 0, accuracy: 1e-4)
        let north = pose.headRelative(Vec3(0, 1, 0))
        XCTAssertEqual(north.azimuth, -.pi / 2, accuracy: 1e-4)        // north is now on the left
        let up = HeadPose(position: .zero).headRelative(Vec3(0, 0, 1))
        XCTAssertEqual(up.elevation, .pi / 2, accuracy: 1e-4)
    }

    func testBandSplitterReconstructs() {
        var rng = FastRandom(seed: 3)
        let x = (0..<2000).map { _ in rng.bipolar() }
        let b = BandSplitter.split(x, sampleRate: 48_000)
        for i in 0..<x.count { XCTAssertEqual(b[0][i] + b[1][i] + b[2][i], x[i], accuracy: 1e-5) }
    }
}
