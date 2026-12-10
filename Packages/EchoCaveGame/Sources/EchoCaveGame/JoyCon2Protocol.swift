import Foundation

/// Joy-Con 2 (R) over Bluetooth LE: constants and input-report parsing.
///
/// UNVERIFIED: these values come from public reverse-engineering notes
/// (ndeadly/switch2_controller_research, bit-axis-labs blog) and have not been tested on
/// hardware. Every value is a named constant here so it can be corrected in one place
/// once a real controller is connected (use the raw-report log to check).
public enum JoyCon2 {
    public static let nintendoManufacturerID: UInt16 = 0x0553
    public static let productIDRight: UInt16 = 0x2066
    public static let productIDLeft: UInt16 = 0x2067

    public static let serviceUUID = "ab7de9be-89fe-49ad-828f-118f09df7fd0"
    public static let commandWriteUUID = "649d4ac9-8eb7-4e6c-af44-1ea54fe5f005"     // handle 0x0014
    public static let inputNotifyUUID = "ab7de9be-89fe-49ad-828f-118f09df7fd2"      // handle 0x000A
    public static let inputRightNotifyUUID = "d5a9e01e-2ffc-4cca-b20c-8b67142bf442" // handle 0x000E
    public static let rumbleUUID = "fa19b0fb-cd1f-46a7-84a1-bbb09e00c149"           // handle 0x0012
    public static let responseNotifyUUID = "c765a961-d9d8-4d36-a20a-5315b111836a"   // handle 0x001A

    /// Feature mask bits: 0x01 buttons, 0x02 sticks, 0x04 IMU, 0x10 mouse, 0x20 rumble, 0x80 magnetometer.
    public static let featureMask: UInt8 = 0x2F

    /// 8-byte command header: [cmd, 0x91 host→device, 0x01 BLE, sub, 0x00, len, 0x00, 0x00] + payload.
    public static func command(_ cmd: UInt8, sub: UInt8, payload: [UInt8]) -> [UInt8] {
        [cmd, 0x91, 0x01, sub, 0x00, UInt8(payload.count), 0x00, 0x00] + payload
    }

    /// Commands sent after connecting, each followed by `initDelay`.
    public static var initSequence: [[UInt8]] {
        [
            command(0x0C, sub: 0x02, payload: [featureMask, 0, 0, 0]),   // set feature mask
            command(0x0C, sub: 0x04, payload: [featureMask, 0, 0, 0]),   // enable features
            command(0x09, sub: 0x07, payload: [0x01, 0, 0, 0, 0, 0, 0, 0]), // player LED 1 (guess)
        ]
    }
    public static let initDelay = 0.5

    // Report layout (generic input report).
    public static let buttonsOffset = 0x03
    public static let rightStickOffset = 0x0D
    public static let accelOffset = 0x30
    public static let gyroOffset = 0x36
    public static let minimumReportLength = 0x3C

    /// Accelerometer scale, LSB per g (published estimate).
    public static let accelLSBPerG = 4096.0
    /// Gyro scale, LSB per degree/second. NOT PUBLISHED: this is a guess borrowed from the
    /// original Joy-Con. The app's spin calibration replaces it.
    public static let defaultGyroLSBPerDPS = 14.2857

    public struct Buttons: OptionSet, Sendable, Hashable {
        public let rawValue: UInt32
        public init(rawValue: UInt32) { self.rawValue = rawValue }
        public static let y = Buttons(rawValue: 1 << 8)
        public static let x = Buttons(rawValue: 1 << 9)
        public static let b = Buttons(rawValue: 1 << 10)
        public static let a = Buttons(rawValue: 1 << 11)
        public static let sr = Buttons(rawValue: 1 << 12)
        public static let sl = Buttons(rawValue: 1 << 13)
        public static let r = Buttons(rawValue: 1 << 14)
        public static let zr = Buttons(rawValue: 1 << 15)
        public static let plus = Buttons(rawValue: 1 << 17)
        public static let stickClick = Buttons(rawValue: 1 << 18)
        public static let home = Buttons(rawValue: 1 << 20)
        public static let chat = Buttons(rawValue: 1 << 22)
    }

    public struct Report: Equatable, Sendable {
        public var buttons: Buttons
        /// Stick, -1...1 each axis (uncalibrated: neutral 0x800, full range ±0x800).
        public var stick: Vec2
        /// Raw IMU counts.
        public var accelRaw: (Int16, Int16, Int16)
        public var gyroRaw: (Int16, Int16, Int16)

        public static func == (a: Report, b: Report) -> Bool {
            a.buttons == b.buttons && a.stick == b.stick &&
                a.accelRaw == b.accelRaw && a.gyroRaw == b.gyroRaw
        }

        public var accelG: Vec3 {
            Vec3(Double(accelRaw.0), Double(accelRaw.1), Double(accelRaw.2)) * (1 / JoyCon2.accelLSBPerG)
        }
        public func gyroRadPerSec(lsbPerDPS: Double) -> Vec3 {
            Vec3(Double(gyroRaw.0), Double(gyroRaw.1), Double(gyroRaw.2)) * (.pi / 180 / lsbPerDPS)
        }
    }

    public static func parse(_ bytes: [UInt8]) -> Report? {
        guard bytes.count >= minimumReportLength else { return nil }
        func u32(_ o: Int) -> UInt32 {
            UInt32(bytes[o]) | UInt32(bytes[o + 1]) << 8 | UInt32(bytes[o + 2]) << 16 | UInt32(bytes[o + 3]) << 24
        }
        func i16(_ o: Int) -> Int16 { Int16(bitPattern: UInt16(bytes[o]) | UInt16(bytes[o + 1]) << 8) }
        let s = rightStickOffset
        let rawX = Int(bytes[s]) | (Int(bytes[s + 1] & 0x0F) << 8)
        let rawY = Int(bytes[s + 1] >> 4) | (Int(bytes[s + 2]) << 4)
        let stick = Vec2(max(-1, min(1, Double(rawX - 0x800) / 0x700)),
                         max(-1, min(1, Double(rawY - 0x800) / 0x700)))
        return Report(buttons: Buttons(rawValue: u32(buttonsOffset)),
                      stick: stick,
                      accelRaw: (i16(accelOffset), i16(accelOffset + 2), i16(accelOffset + 4)),
                      gyroRaw: (i16(gyroOffset), i16(gyroOffset + 2), i16(gyroOffset + 4)))
    }

    /// Product ID from advertisement manufacturer data, if this looks like a Joy-Con 2.
    /// The exact offset is unverified, so this scans the first bytes for a known PID.
    public static func productID(manufacturerData d: [UInt8]) -> UInt16? {
        guard d.count >= 4 else { return nil }
        let company = UInt16(d[0]) | UInt16(d[1]) << 8
        guard company == nintendoManufacturerID else { return nil }
        for i in 2..<(d.count - 1) {
            let pid = UInt16(d[i]) | UInt16(d[i + 1]) << 8
            if pid == productIDRight || pid == productIDLeft { return pid }
        }
        return nil
    }
}
