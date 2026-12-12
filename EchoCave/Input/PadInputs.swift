import GameController
import UIKit
import EchoCaveGame

/// Any controller iOS supports natively (original Joy-Con, Xbox, PlayStation...).
/// Original Joy-Cons give buttons and stick here, but no motion on iOS.
final class SystemControllerPad: ButtonPad {
    private(set) var controller: GCController?
    private(set) var eventCount = 0
    var onConnect: ((String) -> Void)?

    var name: String { controller?.vendorName ?? "Controller" }
    var isConnected: Bool { controller != nil }

    init() {
        NotificationCenter.default.addObserver(forName: .GCControllerDidConnect, object: nil, queue: .main) { [weak self] n in
            guard let c = n.object as? GCController else { return }
            self?.adopt(c)
        }
        NotificationCenter.default.addObserver(forName: .GCControllerDidDisconnect, object: nil, queue: .main) { [weak self] n in
            if (n.object as? GCController) === self?.controller { self?.controller = nil }
        }
        if let c = GCController.controllers().first { adopt(c) }
    }

    private func adopt(_ c: GCController) {
        controller = c
        c.physicalInputProfile.valueDidChangeHandler = { [weak self] _, _ in self?.eventCount += 1 }
        onConnect?(c.vendorName ?? "Controller")
    }

    var state: PadState {
        guard let p = controller?.physicalInputProfile else { return PadState() }
        var s = PadState()
        let stick = p.dpads[GCInputLeftThumbstick] ?? p.dpads[GCInputRightThumbstick]
            ?? p.dpads.first(where: { $0.key.localizedCaseInsensitiveContains("thumbstick") })?.value
            ?? p.dpads[GCInputDirectionPad]
        if let d = stick { s.stick = Vec2(Double(d.xAxis.value), Double(d.yAxis.value)) }
        for (name, button) in p.buttons where button.isPressed {
            let n = name.lowercased()
            if n.contains("trigger") || n.contains("shoulder") || n == "sl" || n == "sr" {
                s.trigger = true
            } else if n.contains("menu") || n.contains("options") || n.contains("home") {
                s.menu = true
            } else if n.hasPrefix("button") || n.contains("thumbstick button") {
                s.face = true
            }
        }
        return s
    }
}

/// Fallback when no controller is connected: touch and hold anywhere to charge, lift to ping;
/// hold two fingers to walk forward; three fingers = pause.
final class TouchPad: ButtonPad {
    let name = "Touch screen"
    var isConnected: Bool { true }
    private(set) var eventCount = 0
    private var touches = 0

    func touchesChanged(count: Int) {
        touches = count
        eventCount += 1
    }

    var state: PadState {
        PadState(stick: touches == 2 ? Vec2(0, 1) : .zero,
                 trigger: touches == 1,
                 face: false,
                 menu: touches >= 3)
    }
}

/// Full-screen black view that reports how many fingers are down.
final class TouchSurfaceView: UIView {
    var onTouchCount: ((Int) -> Void)?
    private var active = Set<UITouch>()

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .black
        isMultipleTouchEnabled = true
        isAccessibilityElement = true
        accessibilityLabel = "Hidden Echoes"
        accessibilityHint = "Play with your controller. Touch and hold to ping if you have none."
        accessibilityTraits = .allowsDirectInteraction
    }
    required init?(coder: NSCoder) { fatalError("not used") }

    override func touchesBegan(_ t: Set<UITouch>, with e: UIEvent?) { active.formUnion(t); onTouchCount?(active.count) }
    override func touchesEnded(_ t: Set<UITouch>, with e: UIEvent?) { active.subtract(t); onTouchCount?(active.count) }
    override func touchesCancelled(_ t: Set<UITouch>, with e: UIEvent?) { active.subtract(t); onTouchCount?(active.count) }
}
