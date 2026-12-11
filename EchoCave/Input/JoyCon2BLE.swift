import CoreBluetooth
import EchoCaveGame
import QuartzCore

/// Joy-Con 2 (R) connected directly over Bluetooth LE (iOS's GameController framework
/// gives no motion for Joy-Cons). Acts as both the button pad and the aiming wand.
///
/// UNTESTED ON HARDWARE. Protocol constants live in `JoyCon2` (EchoCaveGame). The first
/// 300 raw reports after each connection are written to Documents/JoyCon2-raw.txt so the
/// byte layout can be checked against the real controller.
final class JoyCon2BLE: NSObject, ButtonPad, MotionWand, CBCentralManagerDelegate, CBPeripheralDelegate {
    let name = "Joy-Con 2"
    let calibrationKey = "wand.joycon2"

    /// Called on the main queue when the controller connects and its features are enabled.
    var onReady: (() -> Void)?
    var onDisconnect: (() -> Void)?

    private(set) var isConnected = false
    private(set) var state = PadState()
    private(set) var latest: WandSample?
    private(set) var eventCount = 0
    private(set) var updateCount = 0

    /// Gyro scale (LSB per degree/s). Unpublished: measured by the spin calibration.
    var gyroLSBPerDPS: Double {
        get { UserDefaults.standard.object(forKey: "joycon2.gyroScale") as? Double ?? JoyCon2.defaultGyroLSBPerDPS }
        set { UserDefaults.standard.set(newValue, forKey: "joycon2.gyroScale") }
    }
    var hasMeasuredGyroScale: Bool { UserDefaults.standard.object(forKey: "joycon2.gyroScale") != nil }
    /// Which controller axis points forward when held like a torch (to confirm on hardware).
    var pointingAxis = Vec3(0, 1, 0)

    /// Raw gyro counts summed around the vertical axis, for the spin calibration.
    private(set) var spinAccumulator = 0.0

    var isActive: Bool { isConnected && latest != nil }

    private var central: CBCentralManager!
    private var peripheral: CBPeripheral?
    private var commandChar: CBCharacteristic?
    private let queue = DispatchQueue(label: "joycon2.ble", qos: .userInteractive)
    private var filter = OrientationFilter()
    private var lastReportTime: TimeInterval?
    private var rawLog: [String] = []

    override init() {
        super.init()
        central = CBCentralManager(delegate: self, queue: queue,
                                   options: [CBCentralManagerOptionRestoreIdentifierKey: "echocave.joycon2"])
    }

    func resetSpin() { queue.async { self.spinAccumulator = 0 } }

    // MARK: Scanning and connecting

    func centralManagerDidUpdateState(_ c: CBCentralManager) {
        guard c.state == .poweredOn else { return }
        // Scan for everything and filter on manufacturer data: the controller may not
        // advertise its service UUID.
        c.scanForPeripherals(withServices: nil, options: [CBCentralManagerScanOptionAllowDuplicatesKey: false])
    }

    func centralManager(_ c: CBCentralManager, willRestoreState dict: [String: Any]) {
        if let p = (dict[CBCentralManagerRestoredStatePeripheralsKey] as? [CBPeripheral])?.first {
            peripheral = p
            p.delegate = self
        }
    }

    func centralManager(_ c: CBCentralManager, didDiscover p: CBPeripheral,
                        advertisementData ad: [String: Any], rssi: NSNumber) {
        guard peripheral == nil,
              let data = ad[CBAdvertisementDataManufacturerDataKey] as? Data,
              JoyCon2.productID(manufacturerData: [UInt8](data)) == JoyCon2.productIDRight else { return }
        peripheral = p
        p.delegate = self
        c.stopScan()
        c.connect(p)
    }

    func centralManager(_ c: CBCentralManager, didConnect p: CBPeripheral) {
        p.discoverServices(nil)
    }

    func centralManager(_ c: CBCentralManager, didDisconnectPeripheral p: CBPeripheral, error: Error?) {
        peripheral = nil
        commandChar = nil
        DispatchQueue.main.async {
            self.isConnected = false
            self.state = PadState()
            self.latest = nil
            self.onDisconnect?()
        }
        c.scanForPeripherals(withServices: nil, options: nil)
    }

    func centralManager(_ c: CBCentralManager, didFailToConnect p: CBPeripheral, error: Error?) {
        peripheral = nil
        c.scanForPeripherals(withServices: nil, options: nil)
    }

    // MARK: Services

    func peripheral(_ p: CBPeripheral, didDiscoverServices error: Error?) {
        p.services?.forEach { p.discoverCharacteristics(nil, for: $0) }
    }

    func peripheral(_ p: CBPeripheral, didDiscoverCharacteristicsFor s: CBService, error: Error?) {
        for ch in s.characteristics ?? [] {
            let id = ch.uuid.uuidString.lowercased()
            if id == JoyCon2.inputNotifyUUID || id == JoyCon2.inputRightNotifyUUID || id == JoyCon2.responseNotifyUUID {
                p.setNotifyValue(true, for: ch)
            }
            if id == JoyCon2.commandWriteUUID {
                commandChar = ch
                sendInitSequence(to: p, via: ch)
            }
        }
    }

    private func sendInitSequence(to p: CBPeripheral, via ch: CBCharacteristic) {
        // Commands need ~500 ms gaps; schedule them rather than sleeping on the BLE queue.
        for (i, cmd) in JoyCon2.initSequence.enumerated() {
            queue.asyncAfter(deadline: .now() + JoyCon2.initDelay * Double(i)) {
                p.writeValue(Data(cmd), for: ch, type: .withoutResponse)
            }
        }
        queue.asyncAfter(deadline: .now() + JoyCon2.initDelay * Double(JoyCon2.initSequence.count)) {
            self.rawLog = []
            DispatchQueue.main.async {
                self.isConnected = true
                self.onReady?()
            }
        }
    }

    // MARK: Reports

    func peripheral(_ p: CBPeripheral, didUpdateValueFor ch: CBCharacteristic, error: Error?) {
        guard let data = ch.value else { return }
        let bytes = [UInt8](data)
        logRaw(ch.uuid.uuidString, bytes)
        guard let r = JoyCon2.parse(bytes) else { return }

        let now = CACurrentMediaTime()
        let dt = lastReportTime.map { min(0.05, max(0.001, now - $0)) } ?? (1.0 / 120)
        lastReportTime = now
        let gyro = r.gyroRadPerSec(lsbPerDPS: gyroLSBPerDPS)
        let accel = r.accelG
        filter.update(gyro: gyro, accel: accel, dt: dt)

        // Spin calibration: gyro counts about the world vertical, integrated.
        let up = filter.rotateInverse(Vec3(0, 0, 1))
        let rawGyro = Vec3(Double(r.gyroRaw.0), Double(r.gyroRaw.1), Double(r.gyroRaw.2))
        spinAccumulator += rawGyro.dot(up) * dt

        let aim = filter.aim(axis: pointingAxis)
        let gravityUp = accel.normalized
        let userAccel = accel - gravityUp       // gravity is 1 g along "up"
        let sample = WandSample(rawAzimuth: aim.azimuth, pitch: aim.pitch,
                                angularSpeed: gyro.length,
                                userAccel: userAccel.length,
                                verticalAccel: userAccel.dot(gravityUp),
                                time: now)
        let b = r.buttons
        let pad = PadState(stick: r.stick,
                           trigger: b.contains(.zr) || b.contains(.r),
                           face: !b.intersection([.a, .b, .x, .y, .stickClick]).isEmpty,
                           menu: b.contains(.plus) || b.contains(.home))
        DispatchQueue.main.async {
            if pad != self.state { self.eventCount += 1 }
            self.state = pad
            self.latest = sample
            self.updateCount += 1
        }
    }

    private func logRaw(_ uuid: String, _ bytes: [UInt8]) {
        guard rawLog.count < 300 else { return }
        rawLog.append(String(uuid.prefix(8)) + " " + bytes.map { String(format: "%02x", $0) }.joined(separator: " "))
        if rawLog.count == 300 || rawLog.count % 50 == 0 {
            let text = rawLog.joined(separator: "\n")
            if let dir = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first {
                try? text.write(to: dir.appendingPathComponent("JoyCon2-raw.txt"), atomically: true, encoding: .utf8)
            }
        }
    }
}
