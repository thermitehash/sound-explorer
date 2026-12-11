import CoreMotion
import EchoCaveGame
import QuartzCore

/// The iPhone held like a torch (top edge pointing forward) as the aiming wand.
final class PhoneWand: MotionWand {
    let name = "iPhone"
    let calibrationKey = "wand.iphone"
    private let motion = CMMotionManager()
    private(set) var latest: WandSample?
    private(set) var updateCount = 0

    var isActive: Bool { motion.isDeviceMotionActive }

    func start() {
        guard motion.isDeviceMotionAvailable, !motion.isDeviceMotionActive else { return }
        motion.deviceMotionUpdateInterval = 1.0 / 60
        motion.startDeviceMotionUpdates(using: .xArbitraryCorrectedZVertical, to: .main) { [weak self] m, _ in
            guard let self, let m else { return }
            self.handle(m)
        }
    }

    func stop() { motion.stopDeviceMotionUpdates() }

    private func handle(_ m: CMDeviceMotion) {
        updateCount += 1
        // The phone's top edge (device +y) in the reference frame: second row of the
        // attitude matrix. If this convention is mirrored on some device, the turn-right
        // calibration step learns the sign, so aiming still works.
        let r = m.attitude.rotationMatrix
        let hx = r.m21, hy = r.m22
        var azimuth = latest?.rawAzimuth ?? 0
        if hx * hx + hy * hy > 0.02 { azimuth = atan2(hy, hx) }
        // Pitch from gravity: unambiguous. Gravity is (0, -1, 0) when the top edge points up.
        let g = m.gravity
        let pitch = asin(max(-1, min(1, -g.y)))
        let rr = m.rotationRate
        let ua = m.userAcceleration
        let vertical = -(ua.x * g.x + ua.y * g.y + ua.z * g.z)
        latest = WandSample(rawAzimuth: azimuth, pitch: pitch,
                            angularSpeed: (rr.x * rr.x + rr.y * rr.y + rr.z * rr.z).squareRoot(),
                            userAccel: (ua.x * ua.x + ua.y * ua.y + ua.z * ua.z).squareRoot(),
                            verticalAccel: vertical,
                            time: CACurrentMediaTime())
    }
}

/// Head direction from AirPods (or other supported headphones).
final class HeadTracker: NSObject, CMHeadphoneMotionManagerDelegate {
    private let manager = CMHeadphoneMotionManager()
    private(set) var rawYaw: Double = 0
    private(set) var lastUpdate: TimeInterval = 0
    private(set) var updateCount = 0

    /// True while fresh head data is arriving.
    var isTracking: Bool { CACurrentMediaTime() - lastUpdate < 1.0 }

    func start() {
        guard manager.isDeviceMotionAvailable, !manager.isDeviceMotionActive else { return }
        manager.delegate = self
        manager.startDeviceMotionUpdates(to: .main) { [weak self] m, _ in
            guard let self, let m else { return }
            self.rawYaw = m.attitude.yaw
            self.lastUpdate = CACurrentMediaTime()
            self.updateCount += 1
        }
    }

    func headphoneMotionManagerDidConnect(_ manager: CMHeadphoneMotionManager) {}
    func headphoneMotionManagerDidDisconnect(_ manager: CMHeadphoneMotionManager) {}
}
