import Foundation

/// Turns a raw sensor angle (arbitrary zero, unknown sign) into a world heading.
///
/// Sensors report yaw in their own frame and conventions differ between devices, so the
/// game learns both from the player: press a button facing forward (zero), then turn a
/// quarter turn to the right and press again (sign). The sign is remembered per device.
public struct HeadingCalibration: Equatable, Sendable, Codable {
    public var zero: Double = 0
    public var sign: Double = 1
    public init(zero: Double = 0, sign: Double = 1) { self.zero = zero; self.sign = sign }

    public func heading(raw: Double) -> Double { wrapAngle(sign * wrapAngle(raw - zero)) }

    /// Makes the current raw angle mean `heading`.
    public mutating func align(raw: Double, to heading: Double = 0) {
        zero = wrapAngle(raw - sign * heading)
    }

    /// Learns the sign from a turn the player made to the right (clockwise).
    /// Returns false if the turn was too small to trust (under ~40°).
    public mutating func learnSign(rawBefore: Double, rawAfter: Double) -> Bool {
        let d = wrapAngle(rawAfter - rawBefore)
        guard abs(d) >= 0.7 else { return false }
        sign = d > 0 ? 1 : -1
        return true
    }
}

/// Charge model for the hold-and-release ping: the longer the hold, the stronger the ping.
public struct ChargeMeter: Sendable {
    public var minimum = 0.15
    public var fullAfter = 1.2           // s of holding for a full-strength ping
    public private(set) var heldFor: Double = 0
    public private(set) var isCharging = false
    public init() {}

    public mutating func begin() { isCharging = true; heldFor = 0 }
    public mutating func hold(dt: Double) { if isCharging { heldFor += dt } }
    /// Ease-out curve from `minimum` to 1, capped.
    public var strength: Double {
        let x = min(1, heldFor / fullAfter)
        return minimum + (1 - minimum) * (1 - (1 - x) * (1 - x))
    }
    /// Index of the charge "tick" reached (0...4), for haptic and sound steps.
    public var tick: Int { Int((min(1, heldFor / fullAfter) * 4).rounded(.down)) }
    public mutating func release() -> Double {
        let s = strength
        isCharging = false
        heldFor = 0
        return s
    }
}

/// Detects a net-like swing from angular speed (rad/s) and/or acceleration (g).
public struct SwingDetector: Sendable {
    public var angularThreshold = 6.0
    public var accelThreshold = 1.6
    public var refractory = 0.6
    private var lastSwing = -Double.infinity
    public init() {}

    public mutating func feed(angularSpeed: Double, userAccel: Double, time: Double) -> Bool {
        guard time - lastSwing >= refractory else { return false }
        if angularSpeed >= angularThreshold || userAccel >= accelThreshold {
            lastSwing = time
            return true
        }
        return false
    }
    public var lastSwingTime: Double { lastSwing }
}

/// Notices the player walking for real (the joystick does the walking) so the game can
/// remind them to stay in their safe spot.
public struct StepWatcher: Sendable {
    public var threshold = 0.18          // g, vertical bounce per step
    public var minInterval = 0.3
    public var window = 4.0
    public var stepsToWarn = 6
    private var steps: [Double] = []
    private var above = false
    public init() {}

    /// `verticalAccel` = user acceleration along gravity, in g. Ignore while swinging.
    public mutating func feed(verticalAccel: Double, time: Double, swinging: Bool) -> Bool {
        steps.removeAll { time - $0 > window }
        if swinging { above = false; return false }
        if verticalAccel > threshold && !above {
            above = true
            if (steps.last.map { time - $0 >= minInterval } ?? true) { steps.append(time) }
        } else if verticalAccel < threshold * 0.5 {
            above = false
        }
        return steps.count >= stepsToWarn
    }
}

/// Orientation from a gyro and accelerometer (for controllers that only give raw IMU).
/// A small complementary filter: integrates the gyro, pulls tilt towards gravity.
public struct OrientationFilter: Sendable {
    /// Rotation from device frame to a world frame with z up (w, x, y, z).
    public private(set) var q: (w: Double, x: Double, y: Double, z: Double) = (1, 0, 0, 0)
    public var gravityGain = 0.02
    public init() {}

    /// gyro in rad/s (device frame), accel in g (device frame, includes gravity).
    public mutating func update(gyro: Vec3, accel: Vec3, dt: Double) {
        // Gravity correction: compare measured "up" with predicted up in device frame.
        var g = gyro
        let a = accel.normalized
        if a.length > 0.5 {
            let up = rotateInverse(Vec3(0, 0, 1))
            // error = a x up (both device frame)
            let e = Vec3(a.y * up.z - a.z * up.y, a.z * up.x - a.x * up.z, a.x * up.y - a.y * up.x)
            g = g + e * (gravityGain / max(dt, 1e-3))
        }
        let (w, x, y, z) = q
        let hx = g.x * dt * 0.5, hy = g.y * dt * 0.5, hz = g.z * dt * 0.5
        var nq = (w: w - x * hx - y * hy - z * hz,
                  x: x + w * hx + y * hz - z * hy,
                  y: y + w * hy - x * hz + z * hx,
                  z: z + w * hz + x * hy - y * hx)
        let n = (nq.w * nq.w + nq.x * nq.x + nq.y * nq.y + nq.z * nq.z).squareRoot()
        nq = (nq.w / n, nq.x / n, nq.y / n, nq.z / n)
        q = nq
    }

    /// Device vector expressed in the world frame.
    public func rotate(_ v: Vec3) -> Vec3 {
        let (w, x, y, z) = q
        let tx = 2 * (y * v.z - z * v.y), ty = 2 * (z * v.x - x * v.z), tz = 2 * (x * v.y - y * v.x)
        return Vec3(v.x + w * tx + (y * tz - z * ty),
                    v.y + w * ty + (z * tx - x * tz),
                    v.z + w * tz + (x * ty - y * tx))
    }

    /// World vector expressed in the device frame.
    public func rotateInverse(_ v: Vec3) -> Vec3 {
        let (w, x, y, z) = q
        let c = OrientationFilter(conj: (w, -x, -y, -z))
        return c.rotate(v)
    }

    private init(conj: (Double, Double, Double, Double)) { q = (conj.0, conj.1, conj.2, conj.3) }

    /// Raw azimuth (counter-clockwise from world x) and pitch of a device axis.
    public func aim(axis: Vec3) -> (azimuth: Double, pitch: Double) {
        let p = rotate(axis)
        let pitch = asin(max(-1, min(1, p.z / max(p.length, 1e-9))))
        return (atan2(p.y, p.x), pitch)
    }
}
