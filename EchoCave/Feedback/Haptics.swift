import CoreHaptics

/// Vibration on the phone. (Joy-Con 2 rumble needs an unpublished 42-byte packet format,
/// so the phone carries all haptics for now. When the phone is the wand it is in the hand,
/// which is where the feedback belongs anyway.)
final class Haptics {
    enum Effect {
        case chargeTick(Int)      // 1...4
        case chargeFull
        case bump
        case mothInReach
        case caught
        case confirm
    }

    private var engine: CHHapticEngine?

    init() {
        guard CHHapticEngine.capabilitiesForHardware().supportsHaptics else { return }
        engine = try? CHHapticEngine()
        engine?.playsHapticsOnly = true
        engine?.resetHandler = { [weak self] in try? self?.engine?.start() }
        engine?.stoppedHandler = { [weak self] _ in try? self?.engine?.start() }
        try? engine?.start()
    }

    func play(_ effect: Effect) {
        guard let engine else { return }
        let events: [CHHapticEvent]
        switch effect {
        case .chargeTick(let n):
            events = [transient(0.15 + 0.1 * Float(n), sharp: 0.3 + 0.1 * Float(n), at: 0)]
        case .chargeFull:
            events = [transient(0.8, sharp: 0.9, at: 0), transient(0.6, sharp: 0.9, at: 0.06)]
        case .bump:
            events = [CHHapticEvent(eventType: .hapticContinuous,
                                    parameters: [param(.hapticIntensity, 1), param(.hapticSharpness, 0.1)],
                                    relativeTime: 0, duration: 0.12)]
        case .mothInReach:
            events = [transient(0.35, sharp: 0.6, at: 0), transient(0.35, sharp: 0.6, at: 0.09)]
        case .caught:
            events = [transient(0.9, sharp: 0.5, at: 0),
                      CHHapticEvent(eventType: .hapticContinuous,
                                    parameters: [param(.hapticIntensity, 0.5), param(.hapticSharpness, 0.3)],
                                    relativeTime: 0.05, duration: 0.25)]
        case .confirm:
            events = [transient(0.5, sharp: 0.5, at: 0)]
        }
        do {
            let player = try engine.makePlayer(with: CHHapticPattern(events: events, parameters: []))
            try player.start(atTime: CHHapticTimeImmediate)
        } catch {
            try? engine.start()
        }
    }

    private func param(_ id: CHHapticEvent.ParameterID, _ v: Float) -> CHHapticEventParameter {
        CHHapticEventParameter(parameterID: id, value: v)
    }

    private func transient(_ intensity: Float, sharp: Float, at t: TimeInterval) -> CHHapticEvent {
        CHHapticEvent(eventType: .hapticTransient,
                      parameters: [param(.hapticIntensity, intensity), param(.hapticSharpness, sharp)],
                      relativeTime: t)
    }
}
