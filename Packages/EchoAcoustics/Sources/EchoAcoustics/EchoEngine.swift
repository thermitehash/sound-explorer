import Foundation

/// What one ping (or one-shot sound) produced, for gameplay and debugging.
public struct EchoInfo: Sendable {
    public var eventID: Int
    public var origin: Vec3
    public var direction: Vec3?
    public var strength: Float
    /// Every early arrival above the hearing floor, sorted by delay.
    public var arrivals: [Arrival]
    /// Reflectors (e.g. moths) whose echo was loud enough to hear.
    public var touchedReflectors: [String]
    /// Reverberation time (s, 1 kHz band) estimated from the traced tail.
    public var reverbTime: Float?
    /// Distance to the first wall echo along the path, if any (metres, one way).
    public var nearestWallDistance: Float?
}

/// The live acoustics engine: holds the cave, the listener, live emitters and
/// moving reflectors; traces each sound event on a background queue; and
/// renders binaural stereo on the audio thread.
///
/// Threading: every public method except `render` may be called from any
/// thread. `render` must be called from one thread only (the audio thread).
public final class EchoEngine: @unchecked Sendable {
    public let sampleRate: Float

    // Tunables (read when an event is traced).
    /// Master output gain before the soft limiter.
    public var outputGain: Float = 2
    /// The ping as heard directly from your own hand is far louder than its
    /// echoes (as it is for bats). Scale it down for comfort.
    public var selfSoundGain: Float = 0.15
    /// Quietest audible sound, dB full scale. Echoes below it are not traced.
    public var hearingFloorDB: Float = -66
    /// Extra loudness (dB) for echoes off reflectors such as moths. At the
    /// pitches people hear, a real moth is so small next to the wavelength
    /// that it barely echoes (that is why bats call ultrasonically). This one
    /// knob makes game creatures findable; the physics behind it (timing,
    /// direction, Rayleigh brightness, Doppler) is unchanged. 0 = fully real.
    public var reflectorEchoBoostDB: Float = 20
    /// Rays for the late tail of a ping. More is smoother and slower.
    public var pingRayCount = 1500
    /// Highest reflection order traced exactly for pings.
    public var pingReflectionOrder = 3
    /// Called on a background queue after each ping or one-shot is traced.
    public var onEchoInfo: ((EchoInfo) -> Void)?

    // Scene, shared with the trace queue.
    private let sceneLock = NSLock()
    private var map: CaveMap
    private var atmosphere: Atmosphere
    private var reflectors: [String: (reflector: Reflector, velocity: Vec3, updated: Double)] = [:]
    private var emitters: [String: (position: Vec3, gain: Float)] = [:]
    private var listener = HeadPose(position: Vec3(0, 0, 1.6))
    private var emitterUpdateScheduled = false
    private var nextEventID = 1

    // Handoff to the audio thread.
    private enum Command {
        case event(stores: [SampleStore], voices: [Voice])
        case addEmitter(id: String, generator: SignalGenerator, gain: Float)
        case removeEmitter(id: String)
        case emitterGain(id: String, gain: Float)
        case emitterPaths(id: String, arrivals: [Arrival])
        case speedOfSound(Float)
    }
    private let commandLock = NSLock()
    private var commands: [Command] = []

    // Audio-thread state.
    private final class LiveEmitter {
        var generator: SignalGenerator
        var splitter: BandSplitter
        let store = SampleStore(ringBands: 3)
        var gain: Float
        var voices: [Int: (voice: Voice, pathGain: BandGains)] = [:]
        init(generator: SignalGenerator, splitter: BandSplitter, gain: Float) {
            self.generator = generator; self.splitter = splitter; self.gain = gain
        }
    }
    private let mixer: BinauralMixer
    private var live: [String: LiveEmitter] = [:]

    private let queue = DispatchQueue(label: "EchoAcoustics.trace", qos: .userInitiated)
    /// When true, tracing happens inline in the calling thread (tests, offline renders).
    public let synchronous: Bool

    public init(map: CaveMap, atmosphere: Atmosphere = Atmosphere(), sampleRate: Float = 48_000, synchronous: Bool = false) {
        self.map = map
        self.atmosphere = atmosphere
        self.sampleRate = sampleRate
        self.synchronous = synchronous
        mixer = BinauralMixer(sampleRate: sampleRate)
        mixer.speedOfSound = atmosphere.speedOfSound
    }

    // MARK: - Scene

    public func setMap(_ newMap: CaveMap) {
        sceneLock.lock(); map = newMap; sceneLock.unlock()
        scheduleEmitterUpdate()
    }

    public var currentMap: CaveMap {
        sceneLock.lock(); defer { sceneLock.unlock() }
        return map
    }

    /// Removes every wall with this id (for example a rubble wall that collapses).
    public func removeWall(id: String) {
        sceneLock.lock()
        map = CaveMap(walls: map.walls.filter { $0.id != id }, ceilingHeight: map.ceilingHeight, floor: map.floor, ceiling: map.ceiling)
        sceneLock.unlock()
        scheduleEmitterUpdate()
    }

    public func setAtmosphere(_ a: Atmosphere) {
        sceneLock.lock(); atmosphere = a; sceneLock.unlock()
        enqueue(.speedOfSound(a.speedOfSound))
        scheduleEmitterUpdate()
    }

    /// Head position and orientation. Yaw 0 = north (+y), positive clockwise
    /// (π/2 = east); pitch positive = up. Call every frame.
    public func setListener(position: Vec3, yaw: Float, pitch: Float = 0) {
        sceneLock.lock()
        let moved = length(position - listener.position) > 0.02
        listener = HeadPose(position: position, yaw: yaw, pitch: pitch)
        sceneLock.unlock()
        if moved { scheduleEmitterUpdate() }
    }

    // MARK: - Reflectors (things the ping bounces off)

    public func addReflector(_ r: Reflector) {
        sceneLock.lock(); reflectors[r.id] = (r, .zero, now()); sceneLock.unlock()
    }

    /// Move a reflector. Its velocity is worked out from successive moves and
    /// shifts the pitch of its echoes (Doppler).
    public func moveReflector(id: String, to p: Vec3) {
        sceneLock.lock()
        if var e = reflectors[id] {
            let t = now()
            let dt = t - e.updated
            if dt > 0.001 && dt < 0.5 {
                let v = (p - e.reflector.position) / Float(dt)
                e.velocity = e.velocity * 0.5 + v * 0.5
            }
            e.reflector.position = p
            e.updated = t
            reflectors[id] = e
        }
        sceneLock.unlock()
    }

    public func removeReflector(id: String) {
        sceneLock.lock(); reflectors[id] = nil; sceneLock.unlock()
    }

    // MARK: - Emitters (things that make continuous sound)

    /// Starts a continuous sound source. `gain` is its amplitude at 1 m.
    public func addEmitter(id: String, position: Vec3, signal: EmitterSignal, gain: Float = 0.3) {
        sceneLock.lock(); emitters[id] = (position, gain); sceneLock.unlock()
        let seed = UInt64(truncatingIfNeeded: id.hashValue) | 1
        enqueue(.addEmitter(id: id, generator: SignalGenerator(signal: signal, sampleRate: sampleRate, seed: seed), gain: gain))
        scheduleEmitterUpdate()
    }

    public func moveEmitter(id: String, to p: Vec3) {
        sceneLock.lock(); emitters[id]?.position = p; sceneLock.unlock()
        scheduleEmitterUpdate()
    }

    public func setEmitterGain(id: String, gain: Float) {
        sceneLock.lock(); emitters[id]?.gain = gain; sceneLock.unlock()
        enqueue(.emitterGain(id: id, gain: gain))
    }

    public func removeEmitter(id: String) {
        sceneLock.lock(); emitters[id] = nil; sceneLock.unlock()
        enqueue(.removeEmitter(id: id))
    }

    // MARK: - Sound events

    /// Fires a sonar ping from `origin` (the torch) along `direction`.
    /// `strength` (0…1, from `PingCharge`) sets loudness, call length and so range.
    /// Returns an event id that matches the later `EchoInfo`.
    @discardableResult
    public func ping(origin: Vec3, direction: Vec3, strength: Float) -> Int {
        let s = clamp(strength, 0, 1)
        let wave = PingSignal.waveform(strength: s, sampleRate: sampleRate)
        return emitEvent(signal: wave, origin: origin, directivity: .sonarBeam(axis: direction), direction: normalize(direction),
                         amplitude: PingSignal.amplitude(strength: s), strength: s,
                         order: pingReflectionOrder, rays: pingRayCount, selfSound: selfSoundGain, diffraction: false)
    }

    /// Plays a short sound (footstep, wall thud, catch) at a place in the cave,
    /// through the same physics: delay, reflections, occlusion, reverb.
    @discardableResult
    public func playOneShot(buffer: [Float], at position: Vec3, gain: Float = 0.5) -> Int {
        emitEvent(signal: buffer, origin: position, directivity: .omni, direction: nil, amplitude: gain, strength: 0,
                  order: 2, rays: 400, selfSound: 1, diffraction: true)
    }

    private func emitEvent(signal: [Float], origin: Vec3, directivity: Directivity, direction: Vec3?, amplitude: Float,
                           strength: Float, order: Int, rays: Int, selfSound: Float, diffraction: Bool) -> Int {
        sceneLock.lock()
        let id = nextEventID; nextEventID += 1
        sceneLock.unlock()
        let work = { [self] in
            self.traceEvent(id: id, signal: signal, origin: origin, directivity: directivity, direction: direction,
                            amplitude: amplitude, strength: strength, order: order, rays: rays, selfSound: selfSound, diffraction: diffraction)
        }
        if synchronous { work() } else { queue.async(execute: work) }
        return id
    }

    private func traceEvent(id: Int, signal: [Float], origin: Vec3, directivity: Directivity, direction: Vec3?,
                            amplitude: Float, strength: Float, order: Int, rays: Int, selfSound: Float, diffraction: Bool) {
        sceneLock.lock()
        let map = self.map, atmosphere = self.atmosphere, head = listener
        let refl = reflectors.values.map { $0 }
        let floorDB = hearingFloorDB
        let boost = powf(10, reflectorEchoBoostDB / 20)
        sceneLock.unlock()

        let floorAmp = powf(10, floorDB / 20)
        let minGain = floorAmp / max(amplitude, 1e-9)
        let maxDistance = min(1 / minGain, 600)
        let tracer = AcousticTracer(map: map, atmosphere: atmosphere, reflectors: refl.map { $0.reflector }, maxOrder: order)
        let ear = head.position
        let c = atmosphere.speedOfSound

        var arrivals = tracer.specularPaths(source: origin, listener: ear, directivity: directivity, maxDistance: maxDistance, minGain: minGain)
        let echoes = tracer.reflectorEchoes(source: origin, listener: ear, directivity: directivity,
                                            maxDistance: maxDistance, minGain: minGain / boost).map { a -> Arrival in
            var b = a; b.gain = a.gain * boost; return b
        }
        arrivals += echoes
        if diffraction {
            arrivals += tracer.diffractedPaths(source: origin, listener: ear, maxDistance: maxDistance).filter { $0.gain.max >= minGain }
        }
        arrivals.sort { $0.delay < $1.delay }

        let duration = clamp(maxDistance / c, 0.3, 2.0)
        let late = tracer.lateField(source: origin, listener: ear, directivity: directivity, rayCount: rays,
                                    duration: duration, seed: UInt64(id) &* 2_654_435_761)

        // Build what the audio thread needs.
        let bands = BandSplitter.split(signal, sampleRate: sampleRate)
        let store = SampleStore(oneShot: bands, startFrame: 0)
        var stores = [store]
        var voices: [Voice] = []
        for a in arrivals {
            var g = a.gain * amplitude
            if a.kind == .direct { g = g * selfSound }
            let v = Voice(store: store, key: a.key, gain: g, delay: Double(a.delay * sampleRate), direction: a.direction, fadeIn: false)
            if case let .reflector(rid) = a.kind, let r = refl.first(where: { $0.reflector.id == rid }) {
                let p = r.reflector.position
                let rate = (dot(r.velocity, normalize(p - origin)) + dot(r.velocity, normalize(p - ear))) / c
                v.delayRate = Double(clamp(rate, -0.2, 0.2))
            }
            voices.append(v)
        }
        var energy = BandGains.zero
        for b in 0..<3 { for x in bands[b] { energy[b] += x * x } }
        for (sector, buf) in TailSynth.sectorBuffers(field: late, signalBandEnergy: energy, amplitude: amplitude,
                                                     sampleRate: sampleRate, seed: UInt64(id)) {
            let s = SampleStore(oneShot: [buf], startFrame: 0)
            stores.append(s)
            voices.append(Voice(store: s, key: -sector - 1, gain: .one, delay: 0,
                                direction: LateField.sectorDirection(sector), fadeIn: false))
        }
        enqueue(.event(stores: stores, voices: voices))

        if let cb = onEchoInfo {
            let touched = Array(Set(echoes.compactMap { a -> String? in
                if case let .reflector(rid) = a.kind { return rid } else { return nil }
            })).sorted()
            // Nearest wall: the shortest single bounce off a wall (not the floor or ceiling).
            let firstWall = arrivals.filter { $0.surfaces.count == 1 && $0.surfaces[0] < map.walls.count && $0.kind == .reflection(order: 1) }
                .min { $0.pathLength < $1.pathLength }
            cb(EchoInfo(eventID: id, origin: origin, direction: direction, strength: strength, arrivals: arrivals,
                        touchedReflectors: touched, reverbTime: late.reverbTime(band: 1),
                        nearestWallDistance: firstWall.map { $0.pathLength / 2 }))
        }
    }

    // MARK: - Emitter paths

    private func scheduleEmitterUpdate() {
        if synchronous { updateEmitterPaths(); return }
        sceneLock.lock()
        if emitterUpdateScheduled || emitters.isEmpty { sceneLock.unlock(); return }
        emitterUpdateScheduled = true
        sceneLock.unlock()
        queue.asyncAfter(deadline: .now() + 1.0 / 30) { [weak self] in self?.updateEmitterPaths() }
    }

    private func updateEmitterPaths() {
        sceneLock.lock()
        emitterUpdateScheduled = false
        let map = self.map, atmosphere = self.atmosphere, ear = listener.position
        let list = emitters
        let floorAmp = powf(10, hearingFloorDB / 20)
        sceneLock.unlock()
        let tracer = AcousticTracer(map: map, atmosphere: atmosphere, maxOrder: 2)
        for (id, e) in list {
            let minGain = floorAmp / max(e.gain, 1e-9)
            let maxD = min(1 / minGain, 400)
            var paths = tracer.specularPaths(source: e.position, listener: ear, maxDistance: maxD, minGain: minGain)
            paths += tracer.diffractedPaths(source: e.position, listener: ear, maxDistance: maxD).filter { $0.gain.max >= minGain }
            enqueue(.emitterPaths(id: id, arrivals: paths))
        }
    }

    // MARK: - Audio thread

    private func enqueue(_ c: Command) {
        commandLock.lock(); commands.append(c); commandLock.unlock()
    }

    private func drainCommands() {
        guard commandLock.try() else { return }
        let cmds = commands
        commands.removeAll(keepingCapacity: true)
        commandLock.unlock()
        for c in cmds {
            switch c {
            case let .event(stores, voices):
                for s in stores { s.origin = mixer.frame }
                mixer.voices.append(contentsOf: voices)
            case let .addEmitter(id, gen, gain):
                if let old = live[id] { for (_, v) in old.voices { v.voice.dying = true; v.voice.targetGain = .zero } }
                let e = LiveEmitter(generator: gen, splitter: BandSplitter(sampleRate: sampleRate), gain: gain)
                e.store.origin = mixer.frame
                live[id] = e
            case let .removeEmitter(id):
                if let e = live.removeValue(forKey: id) {
                    for (_, v) in e.voices { v.voice.dying = true; v.voice.targetGain = .zero }
                }
            case let .emitterGain(id, gain):
                if let e = live[id] {
                    e.gain = gain
                    for (_, v) in e.voices where !v.voice.dying { v.voice.targetGain = v.pathGain * gain }
                }
            case let .emitterPaths(id, arrivals):
                guard let e = live[id] else { continue }
                var seen = Set<Int>()
                for a in arrivals {
                    seen.insert(a.key)
                    let d = Double(a.delay * sampleRate)
                    if let existing = e.voices[a.key], abs(existing.voice.targetDelay - d) < Double(sampleRate) * 0.05 {
                        existing.voice.targetGain = a.gain * e.gain
                        existing.voice.targetDelay = d   // smooth delay change = Doppler
                        existing.voice.direction = a.direction
                        e.voices[a.key] = (existing.voice, a.gain)
                    } else {
                        if let old = e.voices[a.key] { old.voice.dying = true; old.voice.targetGain = .zero }
                        let v = Voice(store: e.store, key: a.key, gain: a.gain * e.gain, delay: d, direction: a.direction, fadeIn: true)
                        e.voices[a.key] = (v, a.gain)
                        mixer.voices.append(v)
                    }
                }
                for (k, v) in e.voices where !seen.contains(k) {
                    v.voice.dying = true; v.voice.targetGain = .zero
                    e.voices[k] = nil
                }
            case let .speedOfSound(c):
                mixer.speedOfSound = c
            }
        }
    }

    /// Renders `frames` samples of binaural stereo. Call from the audio thread only.
    public func render(left: UnsafeMutablePointer<Float>, right: UnsafeMutablePointer<Float>, frames: Int) {
        drainCommands()
        if sceneLock.try() {
            mixer.head = listener
            sceneLock.unlock()
        }
        var done = 0
        while done < frames {
            let n = min(256, frames - done)
            let l = left + done, r = right + done
            for i in 0..<n { l[i] = 0; r[i] = 0 }
            // Emitters write their newest samples into their ring buffers.
            for (_, e) in live {
                let mask = e.store.mask
                var pos = Int(e.store.origin)
                for _ in 0..<n {
                    let (lo, mi, hi) = e.splitter.split(e.generator.next())
                    e.store.bands[0][pos & mask] = lo
                    e.store.bands[1][pos & mask] = mi
                    e.store.bands[2][pos & mask] = hi
                    pos += 1
                }
                e.store.origin = Int64(pos)
            }
            mixer.render(left: l, right: r, frames: n)
            let g = outputGain
            for i in 0..<n { l[i] = softClip(l[i] * g); r[i] = softClip(r[i] * g) }
            done += n
        }
    }

    /// Convenience for tests and offline rendering.
    public func render(frames: Int) -> (left: [Float], right: [Float]) {
        var l = [Float](repeating: 0, count: frames), r = [Float](repeating: 0, count: frames)
        l.withUnsafeMutableBufferPointer { lp in
            r.withUnsafeMutableBufferPointer { rp in
                render(left: lp.baseAddress!, right: rp.baseAddress!, frames: frames)
            }
        }
        return (l, r)
    }

    /// Blocks until queued traces have finished (for tests).
    public func waitForTraces() {
        if !synchronous { queue.sync {} }
    }

    /// Number of voices currently mixing (debug).
    public var activeVoiceCount: Int { mixer.voices.count }

    private func now() -> Double { Date().timeIntervalSince1970 }
}
