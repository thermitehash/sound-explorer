import Foundation

/// Listener head pose. Yaw 0 faces +y (north), positive yaw turns right
/// (toward +x). Pitch positive looks up.
public struct HeadPose: Sendable {
    public var position: Vec3
    public var yaw: Float
    public var pitch: Float
    public init(position: Vec3, yaw: Float = 0, pitch: Float = 0) {
        self.position = position; self.yaw = yaw; self.pitch = pitch
    }

    /// Convert a world direction into head-relative azimuth (radians, positive
    /// to the right, 0 straight ahead, ±π behind) and elevation (positive up).
    public func headRelative(_ worldDir: Vec3) -> (azimuth: Float, elevation: Float) {
        let d = normalize(worldDir)
        // World yaw is measured clockwise from +y, so a rotation by +yaw maps
        // forward (0,1) to (sin yaw, cos yaw). Undo it:
        let x1 = d.x * cos(yaw) - d.y * sin(yaw)
        let y1 = d.x * sin(yaw) + d.y * cos(yaw)
        // Undo pitch (rotation about the head's right axis, x1).
        let cp = cos(pitch), sp = sin(pitch)
        let y2 = y1 * cp + d.z * sp
        let z2 = -y1 * sp + d.z * cp
        let az = atan2(x1, y2)
        let el = asin(clamp(z2, -1, 1))
        return (az, el)
    }
}

/// Parameters that place one sound at one direction for one ear pair, from a
/// structural HRTF model (Brown & Duda 1998): a rigid spherical head gives
/// the time difference (Woodworth) and the high-frequency shadow; a few short
/// pinna echoes whose delays depend on elevation give the up/down cue.
public struct BinauralParams {
    /// Extra delay in samples for each ear (relative to the head centre).
    public var delayL: Float
    public var delayR: Float
    public var shadowAlphaL: Float
    public var shadowAlphaR: Float
    /// Pinna echo delays (samples) and gains, shared by both ears (each ear
    /// uses its own azimuth in the full model; one set is a good, cheap approximation).
    public var pinnaDelays: [Float]
    public var pinnaGains: [Float]

    public static let headRadius: Float = 0.0875
    static let pinnaRho: [Float] = [0.5, -1, 0.5, -0.25, 0.25]
    static let pinnaA: [Float] = [1, 5, 5, 5, 5]
    static let pinnaB: [Float] = [2, 4, 7, 11, 13]
    static let pinnaD: [Float] = [1, 0.5, 0.5, 0.5, 0.5]

    public init(azimuth az: Float, elevation el: Float, sampleRate: Float, speedOfSound c: Float = 343, pinnaAmount: Float = 0.35) {
        let a = BinauralParams.headRadius
        // Lateral angle: angle off the median plane, from the interaural axis.
        let lateral = asin(clamp(sin(az) * cos(el), -1, 1))   // −π/2 … π/2, positive = right
        // Woodworth ITD for a far source: (a/c)(θ + sin θ).
        let itd = a / c * (abs(lateral) + sin(abs(lateral))) * sampleRate
        if lateral >= 0 { delayL = itd; delayR = 0 } else { delayL = 0; delayR = itd }
        // Angle of incidence from each ear's axis (ears at ±90° azimuth).
        let toRight = Vec3(1, 0, 0)
        let dir = Vec3(sin(az) * cos(el), cos(az) * cos(el), sin(el))
        let thetaR = acos(clamp(dot(dir, toRight), -1, 1)) * 180 / .pi
        let thetaL = acos(clamp(dot(dir, -toRight), -1, 1)) * 180 / .pi
        func alpha(_ thetaDeg: Float) -> Float {
            // α(θ) = (1 + αmin/2) + (1 − αmin/2) cos(θ/θmin · 180°), αmin = 0.1, θmin = 150°.
            1.05 + 0.95 * cos(thetaDeg / 150 * 180 * .pi / 180)
        }
        shadowAlphaL = alpha(thetaL)
        shadowAlphaR = alpha(thetaR)
        // Pinna echoes: τ = A·cos(az/2)·sin(D·(90° − el)) + B, in samples at 44.1 kHz.
        let scale = sampleRate / 44_100
        var ds: [Float] = [], gs: [Float] = []
        let elDeg = el * 180 / .pi
        let azHalf = cos(az / 2)
        for k in 1..<5 {
            let t = BinauralParams.pinnaA[k] * azHalf * sin(BinauralParams.pinnaD[k] * (90 - elDeg) * .pi / 180) + BinauralParams.pinnaB[k]
            ds.append(max(t, 0.5) * scale)
            gs.append(BinauralParams.pinnaRho[k] * pinnaAmount)
        }
        pinnaDelays = ds; pinnaGains = gs
    }

    public static func omega0(speedOfSound c: Float = 343) -> Float { c / headRadius }
}
