import AVFoundation

/// Owns the audio session and AVAudioEngine. The physics node (3D world sound) and the
/// stereo "interface" sounds (chimes, hums) both feed the main mixer.
final class AudioSystem {
    let engine = AVAudioEngine()
    let stereo = AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 2)!
    private var uiPlayers: [AVAudioPlayerNode] = []
    private var nextUI = 0
    private var loops: [String: AVAudioPlayerNode] = [:]
    private var worldMixer = AVAudioMixerNode()

    init() {
        configureSession()
        engine.attach(worldMixer)
        engine.connect(worldMixer, to: engine.mainMixerNode, format: stereo)
        for _ in 0..<4 {
            let p = AVAudioPlayerNode()
            engine.attach(p)
            engine.connect(p, to: engine.mainMixerNode, format: stereo)
            uiPlayers.append(p)
        }
        NotificationCenter.default.addObserver(forName: AVAudioSession.interruptionNotification, object: nil, queue: .main) { [weak self] n in
            guard let raw = n.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt,
                  AVAudioSession.InterruptionType(rawValue: raw) == .ended else { return }
            self?.start()
        }
        NotificationCenter.default.addObserver(forName: .AVAudioEngineConfigurationChange, object: engine, queue: .main) { [weak self] _ in
            self?.start()
        }
    }

    private func configureSession() {
        let s = AVAudioSession.sharedInstance()
        try? s.setCategory(.playback, mode: .default, options: [])
        try? s.setPreferredSampleRate(48_000)
        try? s.setPreferredIOBufferDuration(0.005)   // low latency between trigger and ping
        try? s.setActive(true)
    }

    /// Attach the physics engine's source node (3D world sound).
    func attachWorld(_ node: AVAudioNode, format: AVAudioFormat) {
        engine.attach(node)
        engine.connect(node, to: worldMixer, format: format)
    }

    func start() {
        guard !engine.isRunning else { return }
        engine.prepare()
        try? engine.start()
    }

    var headphonesConnected: Bool {
        let wired: Set<AVAudioSession.Port> = [.headphones, .bluetoothA2DP, .bluetoothLE, .bluetoothHFP]
        return AVAudioSession.sharedInstance().currentRoute.outputs.contains { wired.contains($0.portType) }
    }

    /// World volume (lowered while paused). Speech ducking is applied on top of this.
    var worldVolume: Float = 1 { didSet { applyWorldVolume() } }

    /// Set true while the narrator speaks: the cave eases down underneath the voice
    /// and drifts back up afterwards, instead of jumping.
    var speechDuck = false
    private var duck: Float = 1

    /// Call every frame.
    func updateDuck(dt: Double) {
        let target: Float = speechDuck ? 0.55 : 1
        let seconds: Float = speechDuck ? 0.6 : 1.4      // down gently, up more gently
        let step = Float(dt) / seconds * 0.45
        duck = duck < target ? min(target, duck + step) : max(target, duck - step)
        applyWorldVolume()
    }

    private func applyWorldVolume() { worldMixer.outputVolume = worldVolume * duck }

    // MARK: Interface sounds (not spatialised)

    func buffer(_ mono: [Float], pan: Float = 0) -> AVAudioPCMBuffer {
        let b = AVAudioPCMBuffer(pcmFormat: stereo, frameCapacity: AVAudioFrameCount(max(1, mono.count)))!
        b.frameLength = AVAudioFrameCount(mono.count)
        let l = b.floatChannelData![0], r = b.floatChannelData![1]
        let gl = min(1, 1 - pan), gr = min(1, 1 + pan)
        for i in 0..<mono.count { l[i] = mono[i] * gl; r[i] = mono[i] * gr }
        return b
    }

    /// Play a short interface sound. pan: -1 left ... 1 right.
    func play(_ mono: [Float], pan: Float = 0, volume: Float = 1) {
        let p = uiPlayers[nextUI]
        nextUI = (nextUI + 1) % uiPlayers.count
        p.stop()
        p.volume = volume
        p.scheduleBuffer(buffer(mono, pan: pan), at: nil, options: [], completionHandler: nil)
        p.play()
    }

    /// Start (or adjust) a looping interface sound.
    func loop(_ id: String, _ mono: [Float], volume: Float) {
        if let p = loops[id] {
            p.volume = volume
            return
        }
        let p = AVAudioPlayerNode()
        engine.attach(p)
        engine.connect(p, to: engine.mainMixerNode, format: stereo)
        p.volume = volume
        p.scheduleBuffer(buffer(mono), at: nil, options: .loops, completionHandler: nil)
        p.play()
        loops[id] = p
    }

    func setLoopVolume(_ id: String, _ volume: Float) { loops[id]?.volume = volume }

    func stopLoop(_ id: String) {
        guard let p = loops.removeValue(forKey: id) else { return }
        p.stop()
        engine.detach(p)
    }
}
