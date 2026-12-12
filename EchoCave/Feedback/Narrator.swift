import AVFoundation

/// Calm, natural speech for setup and gentle hints only. It waits for a quiet moment
/// (no ping charging, no echoes in flight) and never interrupts itself or the game.
final class Narrator: NSObject, AVSpeechSynthesizerDelegate {
    private let synth = AVSpeechSynthesizer()
    private let voice: AVSpeechSynthesisVoice?
    private var queue: [String] = []
    /// The director tells the narrator when speaking would get in the way.
    var isQuietMoment: () -> Bool = { true }
    var onSpeakingChanged: ((Bool) -> Void)?

    var isSpeaking: Bool { synth.isSpeaking }

    override init() {
        voice = Narrator.calmestVoice()
        super.init()
        synth.delegate = self
        synth.usesApplicationAudioSession = true
    }

    /// Prefer the best installed voice for the user's language (Premium, then Enhanced).
    private static func calmestVoice() -> AVSpeechSynthesisVoice? {
        let lang = AVSpeechSynthesisVoice.currentLanguageCode()
        let prefix = String(lang.prefix(2))
        let voices = AVSpeechSynthesisVoice.speechVoices().filter { $0.language.hasPrefix(prefix) }
        return voices.first { $0.quality == .premium }
            ?? voices.first { $0.quality == .enhanced }
            ?? AVSpeechSynthesisVoice(language: lang)
    }

    func say(_ text: String) {
        guard !queue.contains(text) else { return }
        queue.append(text)
    }

    /// Drop anything not yet spoken (e.g. when a step is done before its line was needed).
    func clearPending() { queue.removeAll() }

    /// Call every frame.
    func pump() {
        guard !synth.isSpeaking, !queue.isEmpty, isQuietMoment() else { return }
        let u = AVSpeechUtterance(string: queue.removeFirst())
        u.voice = voice
        u.rate = AVSpeechUtteranceDefaultSpeechRate * 0.9
        u.pitchMultiplier = 0.95
        u.volume = 0.8
        u.preUtteranceDelay = 0.15
        u.postUtteranceDelay = 0.3
        synth.speak(u)
    }

    func speechSynthesizer(_ s: AVSpeechSynthesizer, didStart u: AVSpeechUtterance) { onSpeakingChanged?(true) }
    func speechSynthesizer(_ s: AVSpeechSynthesizer, didFinish u: AVSpeechUtterance) { onSpeakingChanged?(false) }
    func speechSynthesizer(_ s: AVSpeechSynthesizer, didCancel u: AVSpeechUtterance) { onSpeakingChanged?(false) }
}

/// Every spoken line in one place, so the wording is easy to review and change.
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
