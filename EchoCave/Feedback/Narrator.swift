import AVFoundation

/// Calm, natural speech for setup and gentle hints only. It waits for a quiet moment
/// (no ping charging, no echoes in flight) and never interrupts itself or the game.
///
/// How it stays soothing:
/// - Picks the most natural installed voice: Premium, then Enhanced, matching the
///   user's own accent, skipping novelty and robotic (Eloquence) voices.
/// - Speaks a little slower than normal, one sentence at a time, with a real breath
///   between sentences, instead of one long run-on utterance.
/// - Renders the voice into the game's own audio engine, so it can be warmed and
///   softened (less hiss and harshness, a touch of room) and the cave fades down
///   gently underneath it rather than jumping.
/// If rendering into the engine doesn't work for a voice, it falls back to speaking
/// directly, with the same voice and pacing.
final class Narrator: NSObject, AVSpeechSynthesizerDelegate, @unchecked Sendable {   // used on the main thread only
    private let synth = AVSpeechSynthesizer()
    let voice: AVSpeechSynthesisVoice?
    private var queue: [String] = []
    /// The director tells the narrator when speaking would get in the way.
    var isQuietMoment: () -> Bool = { true }
    var onSpeakingChanged: ((Bool) -> Void)?

    // Pacing
    private let rate: Float
    private let pitch: Float
    private let leadIn = 0.2          // s of silence before a line
    private let breath = 0.55         // s between sentences
    private let tail = 0.45           // s after a line before the cave comes back up

    // Engine path
    private let engine: AVAudioEngine
    private let player = AVAudioPlayerNode()
    private let voiceMixer = AVAudioMixerNode()   // converts the voice's rate to the engine's
    private let eq = AVAudioUnitEQ(numberOfBands: 3)
    private let room = AVAudioUnitReverb()
    private var playerFormat: AVAudioFormat?
    private var converter: AVAudioConverter?
    private var renderIntoEngine = true

    // Current line
    private var speaking = false
    private var text = ""
    private var sentences: [String] = []
    private weak var directUtterance: AVSpeechUtterance?
    private var line = 0               // bumps per line, so stale callbacks are ignored
    private var gotAudio = false

    var isSpeaking: Bool { speaking }

    init(engine: AVAudioEngine) {
        self.engine = engine
        voice = Narrator.calmestVoice()
        let natural = (voice?.quality ?? .default) != .default
        // Neural (Premium/Enhanced) voices sound best near their own pitch; shifting it adds
        // a metallic edge. The basic voices benefit from being a shade lower.
        rate = AVSpeechUtteranceDefaultSpeechRate * (natural ? 0.92 : 0.88)
        pitch = natural ? 1.0 : 0.94
        super.init()
        synth.delegate = self
        synth.usesApplicationAudioSession = true
        // Voice from Personal Voice needs a permission prompt and can't be rendered to
        // buffers; never used, but stay on the direct path to be safe.
        if voice?.voiceTraits.contains(.isPersonalVoice) == true { renderIntoEngine = false }
        setUpChain()
    }

    // MARK: Voice choice

    private static let calmNames: Set<String> = [
        "Ava", "Zoe", "Evan", "Nathan", "Serena", "Jamie", "Matilda", "Allison", "Susan",
        "Tom", "Noelle", "Isha", "Joelle", "Kate", "Lee"
    ]

    /// The best installed voice for the user's language, by naturalness first, then a
    /// matching accent, then a voice known to sound calm.
    static func calmestVoice() -> AVSpeechSynthesisVoice? {
        let lang = AVSpeechSynthesisVoice.currentLanguageCode()
        let prefix = String(lang.prefix(2))
        let candidates = AVSpeechSynthesisVoice.speechVoices().filter { v in
            v.language.hasPrefix(prefix)
                && !v.voiceTraits.contains(.isNoveltyVoice)
                && !v.voiceTraits.contains(.isPersonalVoice)
                && !v.identifier.contains("eloquence")
        }
        func score(_ v: AVSpeechSynthesisVoice) -> Int {
            var s = 0
            switch v.quality {
            case .premium: s += 300
            case .enhanced: s += 200
            default: break
            }
            if v.language == lang { s += 50 }
            if calmNames.contains(v.name) { s += 20 }
            if v.name == "Samantha" { s += 10 }   // the gentlest of the basic voices
            return s
        }
        return candidates.max { score($0) < score($1) } ?? AVSpeechSynthesisVoice(language: lang)
    }

    // MARK: Queue

    func say(_ text: String) {
        guard !queue.contains(text) else { return }
        queue.append(text)
    }

    /// Drop anything not yet spoken (e.g. when a step is done before its line was needed).
    func clearPending() { queue.removeAll() }

    /// Call every frame.
    func pump() {
        guard !speaking, !queue.isEmpty, isQuietMoment() else { return }
        start(queue.removeFirst())
    }

    private func start(_ text: String) {
        line += 1
        speaking = true
        gotAudio = false
        self.text = text
        sentences = Narrator.split(text)
        onSpeakingChanged?(true)
        if renderIntoEngine {
            ensurePlayerRunning()
            player.scheduleBuffer(silence(leadIn), completionHandler: nil)
            renderNext(line: line)
            // If the voice gives us no audio, speak it directly instead.
            let thisLine = line
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in
                guard let self, self.line == thisLine, self.speaking, !self.gotAudio else { return }
                self.renderIntoEngine = false
                self.synth.stopSpeaking(at: .immediate)
                self.player.stop()
                self.sentences = Narrator.split(self.text)
                self.speakNextDirect(line: thisLine, first: true)
            }
        } else {
            speakNextDirect(line: line, first: true)
        }
    }

    private func utterance(_ sentence: String) -> AVSpeechUtterance {
        let u = AVSpeechUtterance(string: sentence)
        u.voice = voice
        u.rate = rate
        u.pitchMultiplier = pitch
        u.volume = 1
        u.prefersAssistiveTechnologySettings = false
        return u
    }

    /// Sentences, so each gets its own breath. Keeps punctuation (it shapes intonation).
    static func split(_ text: String) -> [String] {
        var out: [String] = []
        text.enumerateSubstrings(in: text.startIndex..., options: .bySentences) { sub, _, _, _ in
            if let s = sub?.trimmingCharacters(in: .whitespacesAndNewlines), !s.isEmpty { out.append(s) }
        }
        return out.isEmpty ? [text] : out
    }

    // MARK: Engine path: render to buffers, soften, play

    private func setUpChain() {
        // Gentle "radio host in a quiet room" voicing.
        let warmth = eq.bands[0]
        warmth.filterType = .parametric; warmth.frequency = 220; warmth.bandwidth = 1.2; warmth.gain = 2
        let edge = eq.bands[1]
        edge.filterType = .parametric; edge.frequency = 3_200; edge.bandwidth = 1.0; edge.gain = -2.5
        let air = eq.bands[2]
        air.filterType = .highShelf; air.frequency = 7_000; air.gain = -5
        eq.bands.forEach { $0.bypass = false }
        room.loadFactoryPreset(.smallRoom)
        room.wetDryMix = 9
        player.volume = 0.8

        engine.attach(player)
        engine.attach(voiceMixer)
        engine.attach(eq)
        engine.attach(room)
        let stereo = AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 2)!
        connect(format: AVAudioFormat(standardFormatWithSampleRate: 22_050, channels: 1)!)
        engine.connect(voiceMixer, to: eq, format: stereo)
        engine.connect(eq, to: room, format: stereo)
        engine.connect(room, to: engine.mainMixerNode, format: stereo)
    }

    private func connect(format: AVAudioFormat) {
        engine.disconnectNodeOutput(player)
        engine.connect(player, to: voiceMixer, format: format)
        playerFormat = format
    }

    private func ensurePlayerRunning() {
        if !engine.isRunning { engine.prepare(); try? engine.start() }
        if !player.isPlaying { player.play() }
    }

    private func silence(_ seconds: Double) -> AVAudioPCMBuffer {
        let f = playerFormat!
        let n = AVAudioFrameCount(max(1, seconds * f.sampleRate))
        let b = AVAudioPCMBuffer(pcmFormat: f, frameCapacity: n)!
        b.frameLength = n   // zero-filled
        return b
    }

    private func renderNext(line: Int) {
        guard line == self.line, speaking else { return }
        guard !sentences.isEmpty else {
            // Let the tail ring out, then hand the cave back.
            player.scheduleBuffer(silence(tail), completionCallbackType: .dataPlayedBack) { [weak self] _ in
                DispatchQueue.main.async { self?.finish(line: line) }
            }
            return
        }
        let sentence = sentences.removeFirst()
        let isLast = sentences.isEmpty
        synth.write(utterance(sentence)) { [weak self] buffer in
            DispatchQueue.main.async {
                guard let self, line == self.line, self.speaking, self.renderIntoEngine else { return }
                guard let pcm = buffer as? AVAudioPCMBuffer, pcm.frameLength > 0 else {
                    // End of this sentence.
                    if !isLast { self.player.scheduleBuffer(self.silence(self.breath), completionHandler: nil) }
                    self.renderNext(line: line)
                    return
                }
                guard let out = self.toPlayerFormat(pcm) else { return }
                self.gotAudio = true
                self.ensurePlayerRunning()
                self.player.scheduleBuffer(out, completionHandler: nil)
            }
        }
    }

    /// The synthesizer hands back mono buffers, often 16-bit at 22.05 kHz; the player needs
    /// float. Same sample rate, so no resampling here: the mixer does that.
    private func toPlayerFormat(_ pcm: AVAudioPCMBuffer) -> AVAudioPCMBuffer? {
        let src = pcm.format
        let target = AVAudioFormat(standardFormatWithSampleRate: src.sampleRate, channels: 1)!
        if playerFormat?.sampleRate != target.sampleRate {
            player.stop()
            connect(format: target)
            converter = nil
            player.play()
        }
        if src == target { return pcm }
        if converter == nil || converter?.inputFormat != src {
            converter = AVAudioConverter(from: src, to: target)
        }
        guard let converter,
              let out = AVAudioPCMBuffer(pcmFormat: target, frameCapacity: pcm.frameLength) else { return nil }
        do { try converter.convert(to: out, from: pcm) } catch { return nil }
        return out
    }

    private func finish(line: Int) {
        guard line == self.line, speaking else { return }
        speaking = false
        onSpeakingChanged?(false)
    }

    // MARK: Direct path (fallback)

    private func speakNextDirect(line: Int, first: Bool) {
        guard line == self.line, speaking else { return }
        guard !sentences.isEmpty else { return }
        let u = utterance(sentences.removeFirst())
        u.volume = 0.8
        u.preUtteranceDelay = first ? leadIn : 0
        u.postUtteranceDelay = sentences.isEmpty ? tail : breath
        directUtterance = u
        synth.speak(u)
    }

    func speechSynthesizer(_ s: AVSpeechSynthesizer, didFinish u: AVSpeechUtterance) {
        DispatchQueue.main.async { [self] in
            guard !renderIntoEngine, speaking, u === directUtterance else { return }
            if sentences.isEmpty { finish(line: line) } else { speakNextDirect(line: line, first: false) }
        }
    }

    func speechSynthesizer(_ s: AVSpeechSynthesizer, didCancel u: AVSpeechUtterance) {
        DispatchQueue.main.async { [self] in
            guard !renderIntoEngine, speaking, u === directUtterance else { return }
            finish(line: line)
        }
    }
}

/// Every spoken line in one place, so the wording is easy to review and change.
/// Keep docs/VOICE-LINES.md (the recording script) in step with any change here.
enum Lines {
    static let welcome = "Welcome to Hidden Echoes."
    static let headphones = "This game is made for headphones. Please put them on."
    static let pairJoyCon = "To connect your Joy-Con 2, press and hold the small round sync button on the side that clips onto the console, until its lights run. I'll chime when I hear it."
    static let touchFallback = "No controller yet? You can touch and hold the screen to ping, and use two fingers to walk."
    static let calibrateForward = "Hold your controller like a torch, pointing straight ahead, and press the A button."
    static let calibrateTurn = "Now turn a quarter turn to your right, toward the chime, and press A again."
    static let calibrateRetry = "Let's try that once more. A quarter turn to your right, then press A."
    static let spinCalibrate = "One more thing for this controller. Hold it still in front of you, turn around once, a full circle, and press A when you're back."
    static let ready = "You're in a cave. Listen."
    static let steppingWarning = "Let's stay in one spot. The stick does the walking."
    static let lockedNotice = "Screen locked. I'll keep listening for your controller."
    static let finished = "You found your way out. Press A to play again."

    static func hint(_ stage: Int) -> String? {
        switch stage {
        case 0: return "Hold the trigger, then let go. The longer you hold, the stronger the echo."
        case 1: return "A moth is fluttering ahead. Push the stick to walk, then swing to catch it."
        case 2: return "Turn toward the flutter. The stick always walks the way you face."
        case 3: return "Somewhere in the wall ahead, the echo goes quiet. That's a way through."
        case 4: return "Point higher, or lower. Moths answer when your ping touches them."
        case 5: return "This one is moving. Listen for it coming round the crystal."
        case 6: return "The way out is open. Follow the wind."
        default: return nil
        }
    }
}
