import Foundation
import EchoCaveGame

/// Buttons and stick, as levels (the director detects presses).
struct PadState: Equatable {
    var stick = Vec2.zero
    /// Ping: hold to charge, release to send.
    var trigger = false
    /// Face button: confirm during setup, recentre the aim during play.
    var face = false
    /// Pause / resume.
    var menu = false
}

/// Anything with buttons and a stick: Joy-Con 2 over BLE, a GameController pad, or the touch screen.
protocol ButtonPad: AnyObject {
    var name: String { get }
    var isConnected: Bool { get }
    var state: PadState { get }
    /// Counts input events as they arrive (used by the locked-screen probe).
    var eventCount: Int { get }
}

/// One reading from something held in the hand that can aim and swing.
struct WandSample {
    /// Raw azimuth in the sensor's own frame. Zero and sign are learned by calibration.
    var rawAzimuth: Double
    /// Radians, positive = up (from gravity, so no calibration needed).
    var pitch: Double
    /// rad/s, for swing detection.
    var angularSpeed: Double
    /// g, user acceleration magnitude (gravity removed).
    var userAccel: Double
    /// g, user acceleration along "up", for the step watcher.
    var verticalAccel: Double
    var time: TimeInterval
}

/// The aiming device: the iPhone itself today, the Joy-Con 2 (R) once it is connected.
protocol MotionWand: AnyObject {
    var name: String { get }
    /// Key for remembering this device's calibration sign.
    var calibrationKey: String { get }
    var isActive: Bool { get }
    var latest: WandSample? { get }
    /// Counts motion updates (used by the locked-screen probe).
    var updateCount: Int { get }
}
