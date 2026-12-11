// Offline demo: builds a small cave, fires pings, and writes a binaural WAV
// you can listen to on headphones.
//
//     swift run -c release echo-render demo.wav
import EchoAcoustics
import Foundation

let out = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "echo-demo.wav"
let sr: Float = 48_000

// A chamber 14 m wide and 20 m deep, with a gap in the north wall leading to
// a second, bigger, wetter chamber. A sand floor, a moss patch on the west wall.
let walls: [Wall] = [
    Wall(Vec2(0, 0), Vec2(14, 0)),
    Wall(Vec2(14, 0), Vec2(14, 20)),
    Wall(Vec2(14, 20), Vec2(8, 20)),            // north wall, east part
    Wall(Vec2(6, 20), Vec2(0, 20)),             // north wall, west part (gap 6…8)
    Wall(Vec2(0, 20), Vec2(0, 10), material: .moss),
    Wall(Vec2(0, 10), Vec2(0, 0)),
    // Second chamber.
    Wall(Vec2(14, 20), Vec2(30, 20), material: .wetRock),
    Wall(Vec2(30, 20), Vec2(30, 55), material: .wetRock),
    Wall(Vec2(30, 55), Vec2(-15, 55), material: .wetRock),
    Wall(Vec2(-15, 55), Vec2(-15, 20), material: .wetRock),
    Wall(Vec2(-15, 20), Vec2(0, 20), material: .wetRock),
]
let cave = CaveMap(walls: walls, ceilingHeight: 5, floor: .sand, ceiling: .limestone)
let engine = EchoEngine(map: cave, synchronous: true)
engine.onEchoInfo = { info in
    let moths = info.touchedReflectors.joined(separator: ", ")
    print(String(format: "ping %d  strength %.2f  arrivals %d  nearest wall %.1f m  RT60 %.2f s  moths: %@",
                 info.eventID, info.strength, info.arrivals.count, info.nearestWallDistance ?? -1,
                 info.reverbTime ?? -1, moths.isEmpty ? "-" : moths))
}

let head = Vec3(7, 6, 1.6)
engine.setListener(position: head, yaw: 0)
engine.addReflector(Reflector(id: "moth-1", position: Vec3(10, 14, 1.8), radius: 0.08, material: .mothFur))
engine.addEmitter(id: "drip", position: Vec3(2, 3, 2.5), signal: .drip(rate: 0.7), gain: 0.15)

var left: [Float] = [], right: [Float] = []
func run(_ seconds: Float) {
    let (l, r) = engine.render(frames: Int(seconds * sr))
    left += l; right += r
}
let torch = head + Vec3(0.25, 0.3, -0.3)
func aim(_ yawDeg: Float, _ pitchDeg: Float = 0) -> Vec3 {
    directionVector(yaw: yawDeg * .pi / 180, pitch: pitchDeg * .pi / 180)
}

var charge = PingCharge()
func ping(hold: Double, yaw: Float, pitch: Float = 0, at t: Double) {
    charge.begin(at: t)
    let s = charge.release(at: t + hold)!
    engine.ping(origin: torch, direction: aim(yaw, pitch), strength: s)
    run(2.0)
}

run(0.5)
ping(hold: 0.1, yaw: 0, at: 0)       // tap: faint ping, ahead (north)
ping(hold: 1.5, yaw: 0, at: 3)       // full charge, ahead: hear the gap and the big chamber beyond
ping(hold: 0.8, yaw: -90, at: 6)     // west: the moss wall, dull and close
ping(hold: 0.8, yaw: 90, at: 9)      // east: bare rock, bright
ping(hold: 0.8, yaw: 20, at: 12)     // toward the moth: a tiny high "tick" in the echoes
engine.setListener(position: head, yaw: .pi / 2)
ping(hold: 0.8, yaw: 20, at: 15)     // same ping, head turned right: the scene stays put in the world
// The moth flies toward you while you ping it: its echo is Doppler-shifted up.
for i in 0..<20 {
    engine.moveReflector(id: "moth-1", to: Vec3(10, 14 - Float(i) * 0.15, 1.8))
    Thread.sleep(forTimeInterval: 0.02)
}
ping(hold: 0.8, yaw: 20, at: 18)
// Walk toward the drip: it gets louder and the reflections shift.
for i in 0..<40 {
    engine.setListener(position: head + Vec3(-Float(i) * 0.1, -Float(i) * 0.06, 0), yaw: -.pi / 2)
    run(0.05)
}

// Write a 16-bit stereo WAV.
func wav(_ l: [Float], _ r: [Float], sampleRate: Int) -> Data {
    var d = Data()
    func u32(_ v: UInt32) { var x = v.littleEndian; d.append(Data(bytes: &x, count: 4)) }
    func u16(_ v: UInt16) { var x = v.littleEndian; d.append(Data(bytes: &x, count: 2)) }
    let n = l.count
    d.append("RIFF".data(using: .ascii)!); u32(UInt32(36 + n * 4))
    d.append("WAVEfmt ".data(using: .ascii)!); u32(16); u16(1); u16(2)
    u32(UInt32(sampleRate)); u32(UInt32(sampleRate * 4)); u16(4); u16(16)
    d.append("data".data(using: .ascii)!); u32(UInt32(n * 4))
    for i in 0..<n {
        u16(UInt16(bitPattern: Int16(max(-1, min(1, l[i])) * 32767)))
        u16(UInt16(bitPattern: Int16(max(-1, min(1, r[i])) * 32767)))
    }
    return d
}
try! wav(left, right, sampleRate: Int(sr)).write(to: URL(fileURLWithPath: out))
print("wrote \(out), \(String(format: "%.1f", Float(left.count) / sr)) s")
