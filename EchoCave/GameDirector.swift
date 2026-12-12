import EchoCaveGame
import QuartzCore
import SwiftUI
import UIKit

/// Runs the app: setup (connect, calibrate), the 60 Hz game loop, and turning game events
/// into sound, vibration and speech.
final class GameDirector: ObservableObject {
    enum Phase: Equatable {
        case pairing, calibrateForward, calibrateTurn, spinCalibrate, playing, paused, finished
    }

    // Devices
    private let audio = AudioSystem()
    private let haptics = Haptics()
    private let narrator: Narrator
    private let phoneWand = PhoneWand()
    private let head = HeadTracker()
    private let joyCon2 = JoyCon2BLE()
    private let systemPad = SystemControllerPad()
    let touchPad = TouchPad()

    // Game
    private var game: CaveGame
    private var acoustics: AcousticsBridge
    private(set) var phase: Phase = .pairing
    private var timer: Timer?
    private var lastTick = CACurrentMediaTime()
    private var phaseTime = 0.0

    // Input state
    private var prevPad = PadState()
    private var charge = ChargeMeter()
    private var lastChargeTick = 0
    private var swing = SwingDetector()
    private var steps = StepWatcher()
    private var edgeHumUntil = 0.0
    private var warnedStepping = false
    private var offeredTouch = false
    private var wandCal = HeadingCalibration()
    private var headCal = HeadingCalibration()
    private var calWandRaw = 0.0
    private var calHeadRaw = 0.0
    private var calibratedWandKey: String?
    private var smoothedWandHeading = 0.0

    // World bookkeeping
    private var pendingPings: [Int: Double] = [:]
    private var lastPingTime = 0.0
    private var addedMoths = Set<String>()
    private var addedEmitters = Set<String>()
    private var bat: (from: Vec3, to: Vec3, duration: Double, t: Double)?
    private var footstepCount: UInt64 = 0
    private var savedBrightness: CGFloat?
    private var lockProbe: (time: TimeInterval, pad: Int, wand: Int, head: Int)?

    init() {
        narrator = Narrator(engine: audio.engine)
        let g = CaveGame()
        game = g
        acoustics = AcousticsBridge(level: g.level, walls: g.activeWalls)
        audio.attachWorld(acoustics.node.sourceNode, format: acoustics.node.format)
        audio.start()
        phoneWand.start()
        head.start()

        acoustics.onPingTraced = { [weak self] id, touched in self?.pingTraced(id: id, touched: touched) }
        joyCon2.onReady = { [weak self] in self?.controllerConnected() }
        systemPad.onConnect = { [weak self] _ in self?.controllerConnected() }
        narrator.onSpeakingChanged = { [weak self] speaking in
            self?.audio.speechDuck = speaking
        }
        narrator.isQuietMoment = { [weak self] in
            guard let self else { return true }
            return !self.charge.isCharging && CACurrentMediaTime() - self.lastPingTime > 1.5
        }

        narrator.say(Lines.welcome)
        if !audio.headphonesConnected { narrator.say(Lines.headphones) }
        if joyCon2.isConnected || systemPad.isConnected {
            enter(.calibrateForward)
        } else {
            enter(.pairing)
        }

        let t = Timer(timeInterval: 1.0 / 60, repeats: true) { [weak self] _ in self?.tick() }
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    // MARK: Devices in use

    private var pad: ButtonPad {
        if joyCon2.isConnected { return joyCon2 }
        if systemPad.isConnected { return systemPad }
        return touchPad
    }

    private var wand: MotionWand { joyCon2.isActive ? joyCon2 : phoneWand }

    private var wandHeading: Double {
        guard let s = wand.latest else { return 0 }
        return wandCal.heading(raw: s.rawAzimuth)
    }

    /// Where the head faces. Without head-tracking headphones, the wand stands in for the head.
    private var headHeading: Double {
        head.isTracking ? headCal.heading(raw: head.rawYaw) : smoothedWandHeading
    }

    // MARK: Phases

    private func enter(_ p: Phase) {
        phase = p
        phaseTime = 0
        switch p {
        case .pairing:
            audio.loop("search", Synth.searchPulse, volume: 0.8)
            narrator.say(Lines.pairJoyCon)
        case .calibrateForward:
            audio.stopLoop("search")
            narrator.say(Lines.calibrateForward)
        case .calibrateTurn:
            narrator.say(Lines.calibrateTurn)
        case .spinCalibrate:
            joyCon2.resetSpin()
            narrator.say(Lines.spinCalibrate)
        case .playing:
            narrator.clearPending()
            dimScreen(true)
            if game.time == 0 {
                narrator.say(Lines.ready)
                handle(game.start())
                addAmbient(for: nil)
            }
        case .paused:
            audio.play(Synth.pause, volume: 0.6)
            audio.worldVolume = 0.25
        case .finished:
            narrator.say(Lines.finished)
        }
    }

    private func controllerConnected() {
        audio.play(Synth.connected)
        haptics.play(.confirm)
        if phase == .pairing {
            narrator.clearPending()
            enter(.calibrateForward)
        } else if phase == .playing, calibratedWandKey != wand.calibrationKey {
            // A new wand (Joy-Con 2 arrived mid-game): recalibrate before carrying on.
            enter(.calibrateForward)
        }
    }

    // MARK: Loop

    private func tick() {
        let now = CACurrentMediaTime()
        let dt = min(0.1, now - lastTick)
        lastTick = now
        phaseTime += dt

        let p = pad.state
        let facePressed = p.face && !prevPad.face
        let menuPressed = p.menu && !prevPad.menu
        let triggerPressed = p.trigger && !prevPad.trigger
        let triggerReleased = !p.trigger && prevPad.trigger
        prevPad = p

        if let s = wand.latest {
            let h = wandCal.heading(raw: s.rawAzimuth)
            smoothedWandHeading = wrapAngle(smoothedWandHeading + wrapAngle(h - smoothedWandHeading) * 0.2)
        }

        switch phase {
        case .pairing:
            if phaseTime > 20, !offeredTouch { offeredTouch = true; narrator.say(Lines.touchFallback) }
            // Touch players can start by touching and lifting.
            if triggerReleased || facePressed { enter(.calibrateForward) }
        case .calibrateForward:
            if facePressed || (pad === touchPad && triggerReleased) { calibrateForward() }
        case .calibrateTurn:
            if Int(phaseTime / 1.5) != Int((phaseTime - dt) / 1.5) { audio.play(Synth.confirm, pan: 1, volume: 0.6) }
            if facePressed || (pad === touchPad && triggerReleased) { calibrateTurn() }
        case .spinCalibrate:
            if facePressed { spinCalibrate() }
        case .playing:
            if menuPressed { enter(.paused); break }
            play(dt: dt, now: now, facePressed: facePressed, triggerPressed: triggerPressed, triggerReleased: triggerReleased)
        case .paused:
            if menuPressed || facePressed {
                audio.play(Synth.resume, volume: 0.6)
                audio.worldVolume = 1
                phase = .playing
            }
        case .finished:
            if facePressed { restart() }
        }

        acoustics.setListener(position: game.listenerPosition, heading: headHeading, pitch: 0)
        narrator.pump()
        audio.updateDuck(dt: dt)
    }

    private func play(dt: Double, now: Double, facePressed: Bool, triggerPressed: Bool, triggerReleased: Bool) {
        // Recentre: point the wand where you face and press A.
        if facePressed, head.isTracking, let s = wand.latest {
            wandCal.align(raw: s.rawAzimuth, to: headHeading)
            haptics.play(.confirm)
        }

        // Charge and release.
        if triggerPressed { charge.begin(); lastChargeTick = 0; audio.loop("charge", Synth.chargeHum, volume: 0.05) }
        if charge.isCharging {
            charge.hold(dt: dt)
            audio.setLoopVolume("charge", Float(0.05 + 0.3 * charge.strength))
            if charge.tick > lastChargeTick {
                lastChargeTick = charge.tick
                if charge.tick >= 4 {
                    haptics.play(.chargeFull)
                } else {
                    haptics.play(.chargeTick(charge.tick))
                }
                audio.play(Synth.bell(440 * pow(1.26, Double(charge.tick)), duration: 0.25, gain: 0.08))
            }
        }
        if triggerReleased, charge.isCharging {
            audio.stopLoop("charge")
            firePing(strength: charge.release(), aim: aimDirection)
        }

        // Swing to catch; real walking warning.
        if let s = wand.latest {
            if swing.feed(angularSpeed: s.angularSpeed, userAccel: s.userAccel, time: s.time) {
                acoustics.oneShot(Synth.whoosh(seed: UInt64(now * 1000)), at: handPosition, gain: 0.4)
                handle(game.sweep(heading: wandHeading, pitch: s.pitch))
            }
            let swinging = now - swing.lastSwingTime < 1.0
            if steps.feed(verticalAccel: s.verticalAccel, time: s.time, swinging: swinging) {
                edgeHumUntil = now + 2
                if !warnedStepping { warnedStepping = true; narrator.say(Lines.steppingWarning) }
            }
        }
        if now < edgeHumUntil { audio.loop("edge", Synth.edgeHum, volume: 0.5) } else { audio.stopLoop("edge") }

        handle(game.update(FrameInput(stick: pad.state.stick, headHeading: headHeading, dt: dt)))
        syncWorld(dt: dt)
    }

    private var aimDirection: Vec3 {
        Vec3.direction(heading: wandHeading, pitch: wand.latest?.pitch ?? 0)
    }

    private var handPosition: Vec3 {
        let pos = game.position
        return Vec3(pos, z: game.rules.shoulderHeight) + aimDirection * 0.45
    }

    private func firePing(strength: Double, aim: Vec3) {
        let id = acoustics.ping(origin: handPosition, direction: aim, strength: strength)
        pendingPings[id] = strength
        lastPingTime = CACurrentMediaTime()
    }

    private func pingTraced(id: Int, touched: [String]) {
        guard let strength = pendingPings.removeValue(forKey: id) else { return }
        handle(game.registerPing(strength: strength, touched: Set(touched)))
    }

    /// Wordless teaching: the game charges and releases a ping by itself.
    private func demoPing(strength: Double) {
        audio.loop("demo", Synth.chargeHum, volume: 0.2)
        let hold = 0.3 + 1.0 * strength
        DispatchQueue.main.asyncAfter(deadline: .now() + hold) { [weak self] in
            guard let self else { return }
            self.audio.stopLoop("demo")
            let forward = Vec3.direction(heading: self.headHeading, pitch: 0)
            _ = self.acoustics.ping(origin: Vec3(self.game.position, z: self.game.rules.shoulderHeight) + forward * 0.45,
                                   direction: forward, strength: strength)
            self.lastPingTime = CACurrentMediaTime()
        }
    }

    // MARK: Calibration

    private func calibrateForward() {
        guard let s = wand.latest else { return }
        calWandRaw = s.rawAzimuth
        calHeadRaw = head.rawYaw
        audio.play(Synth.confirm)
        haptics.play(.confirm)
        let d = UserDefaults.standard
        let knownWand = d.object(forKey: wand.calibrationKey + ".sign") as? Double
        let knownHead = d.object(forKey: "head.sign") as? Double
        if let w = knownWand, !head.isTracking || knownHead != nil {
            wandCal.sign = w
            if let h = knownHead { headCal.sign = h }
            finishCalibration()
        } else {
            enter(.calibrateTurn)
        }
    }

    private func calibrateTurn() {
        guard let s = wand.latest else { return }
        var wandOK = wandCal.learnSign(rawBefore: calWandRaw, rawAfter: s.rawAzimuth)
        if head.isTracking, !headCal.learnSign(rawBefore: calHeadRaw, rawAfter: head.rawYaw) { wandOK = false }
        guard wandOK else {
            narrator.say(Lines.calibrateRetry)
            phaseTime = 0
            calWandRaw = s.rawAzimuth
            calHeadRaw = head.rawYaw
            return
        }
        UserDefaults.standard.set(wandCal.sign, forKey: wand.calibrationKey + ".sign")
        if head.isTracking { UserDefaults.standard.set(headCal.sign, forKey: "head.sign") }
        audio.play(Synth.confirm)
        finishCalibration()
    }

    private func spinCalibrate() {
        let counts = abs(joyCon2.spinAccumulator)
        let scale = counts / 360
        guard (5...100).contains(scale) else {
            narrator.say(Lines.spinCalibrate)
            joyCon2.resetSpin()
            return
        }
        joyCon2.gyroLSBPerDPS = scale
        audio.play(Synth.confirm)
        enter(.playing)
    }

    /// Whatever direction the player faces now becomes "north" in the cave.
    private func finishCalibration() {
        if let s = wand.latest { wandCal.align(raw: s.rawAzimuth, to: game.level.startHeading) }
        headCal.align(raw: head.rawYaw, to: game.level.startHeading)
        smoothedWandHeading = game.level.startHeading
        calibratedWandKey = wand.calibrationKey
        if wand === joyCon2, !joyCon2.hasMeasuredGyroScale {
            enter(.spinCalibrate)
        } else {
            enter(.playing)
        }
    }

    // MARK: Events → sound, touch, speech

    private func handle(_ events: [GameEvent]) {
        for e in events { handle(e) }
    }

    private func handle(_ e: GameEvent) {
        switch e {
        case .stageStarted(let s):
            addAmbient(for: s)
        case .stageCompleted:
            narrator.clearPending()
            audio.play(Synth.stageReward)
            haptics.play(.confirm)
        case .demoPing(let s):
            demoPing(strength: s)
        case .footstep(let surface, let p):
            footstepCount += 1
            acoustics.oneShot(Synth.footstep(surface, seed: footstepCount), at: p, gain: 0.35)
        case .bump(let p):
            acoustics.oneShot(Synth.thud(), at: p, gain: 0.6)
            haptics.play(.bump)
        case .mothAppeared(let id):
            if let m = game.moths[id], !addedMoths.contains(id) {
                acoustics.addMoth(id: id, at: m.position, songHz: m.spec.songHz)
                addedMoths.insert(id)
            }
        case .mothEnteredReach:
            haptics.play(.mothInReach)
        case .mothCaught(let id):
            acoustics.mothCaught(id: id)
            if let m = game.moths[id] { acoustics.oneShot(Synth.caught, at: m.position, gain: 0.5) }
            haptics.play(.caught)
        case .sweepMissed:
            break
        case .mothAnswer(let id):
            mothChirp(id, loud: false, after: 0.3)
        case .hintCall(let id):
            for k in 0..<3 { mothChirp(id, loud: true, after: 0.4 * Double(k)) }
        case .spokenHint(let s):
            if let line = Lines.hint(s.rawValue) { narrator.say(line) }
        case .gateOpened(let tag):
            for w in game.level.walls where w.tag == tag {
                acoustics.removeWall(id: w.id)
                let mid = (w.segment.a + w.segment.b) * 0.5
                acoustics.oneShot(Synth.rubble(), at: Vec3(mid, z: 1.0), gain: 0.7)
            }
        case .batFlyby(let from, let to, let duration):
            if bat == nil {
                acoustics.addLoop(id: "bat", Synth.batCalls, at: from, gain: 0.3)
                bat = (from, to, duration, 0)
            }
        case .levelComplete:
            for m in game.caughtMoths { acoustics.setGain(id: "song." + m.spec.id, 0.4) }
            audio.play(Synth.arpeggio([523.25, 659.25, 783.99, 1046.5, 1318.5], spacing: 0.18))
            dimScreen(false)
            enter(.finished)
        }
    }

    private func mothChirp(_ id: String, loud: Bool, after delay: Double) {
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
            guard let self, let m = self.game.moths[id], !m.caught else { return }
            self.acoustics.oneShot(Synth.mothChirp(m.spec.songHz, loud: loud), at: m.position, gain: loud ? 0.6 : 0.3)
        }
    }

    private func addAmbient(for stage: Stage?) {
        for a in game.level.ambient where a.fromStage == stage && !addedEmitters.contains(a.id) {
            switch a.kind {
            case .drip: acoustics.addDrip(id: a.id, at: a.position)
            case .wind: acoustics.addLoop(id: a.id, Synth.wind, at: a.position, gain: 0.35)
            }
            addedEmitters.insert(a.id)
        }
    }

    private func syncWorld(dt: Double) {
        for (id, m) in game.moths where addedMoths.contains(id) {
            acoustics.moveMoth(id: id, to: m.position, caught: m.caught)
        }
        if var b = bat {
            b.t += dt
            let f = min(1, b.t / b.duration)
            acoustics.moveEmitter(id: "bat", to: b.from + (b.to - b.from) * f)
            if f >= 1 { acoustics.removeEmitter(id: "bat"); bat = nil } else { bat = b }
        }
    }

    private func restart() {
        for id in addedMoths { acoustics.removeEmitter(id: "song." + id) }
        for id in addedEmitters { acoustics.removeEmitter(id: id) }
        if bat != nil { acoustics.removeEmitter(id: "bat"); bat = nil }
        addedMoths = []
        addedEmitters = []
        game = CaveGame()
        acoustics.engine.setMap(AcousticsBridge.caveMap(level: game.level, walls: game.activeWalls))
        enter(.calibrateForward)
    }

    // MARK: Screen and locked play

    private func dimScreen(_ dim: Bool) {
        UIApplication.shared.isIdleTimerDisabled = dim
        if dim {
            if savedBrightness == nil { savedBrightness = UIScreen.main.brightness }
            UIScreen.main.brightness = 0
        } else if let b = savedBrightness {
            UIScreen.main.brightness = b
            savedBrightness = nil
        }
    }

    /// Locked-screen test: keep playing in the background and count what still arrives.
    func scenePhaseChanged(_ p: ScenePhase) {
        switch p {
        case .background:
            if let b = savedBrightness { UIScreen.main.brightness = b }
            lockProbe = (CACurrentMediaTime(), pad.eventCount, wand.updateCount, head.updateCount)
            if phase == .playing { narrator.say(Lines.lockedNotice) }
        case .active:
            if savedBrightness != nil { UIScreen.main.brightness = 0 }
            if let probe = lockProbe {
                reportLockedPlay(probe)
                lockProbe = nil
            }
        default:
            break
        }
    }

    private func reportLockedPlay(_ probe: (time: TimeInterval, pad: Int, wand: Int, head: Int)) {
        let seconds = CACurrentMediaTime() - probe.time
        guard seconds > 5 else { return }
        let padEvents = pad.eventCount - probe.pad
        let wandUpdates = wand.updateCount - probe.wand
        let headUpdates = head.updateCount - probe.head
        let report = """
        Locked-screen test, \(Date())
        Locked for \(Int(seconds)) s
        Controller (\(pad.name)) input events: \(padEvents)
        Wand (\(wand.name)) motion updates: \(wandUpdates) (\(Int(Double(wandUpdates) / seconds)) per second)
        Headphone motion updates: \(headUpdates)
        """
        if let dir = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first {
            let url = dir.appendingPathComponent("LockedPlayReport.txt")
            let old = (try? String(contentsOf: url, encoding: .utf8)) ?? ""
            try? (old + report + "\n\n").write(to: url, atomically: true, encoding: .utf8)
        }
        narrator.say("While the screen was locked, the controller sent \(padEvents) inputs, and motion sent \(wandUpdates) updates.")
    }
}
