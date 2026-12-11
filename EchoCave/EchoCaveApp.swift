import SwiftUI
import UIKit

@main
struct EchoCaveApp: App {
    @StateObject private var director = GameDirector()
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            GameScreen(touchPad: director.touchPad)
                .ignoresSafeArea()
                .statusBarHidden(true)
                .persistentSystemOverlays(.hidden)
                .onChange(of: scenePhase) { _, phase in director.scenePhaseChanged(phase) }
        }
    }
}

/// A black screen. There is nothing to see: the game is sound and touch only.
/// Touches are passed to the touch fallback pad (for testing without a controller).
struct GameScreen: UIViewRepresentable {
    let touchPad: TouchPad

    func makeUIView(context: Context) -> TouchSurfaceView {
        let v = TouchSurfaceView(frame: .zero)
        v.onTouchCount = { [touchPad] n in touchPad.touchesChanged(count: n) }
        return v
    }

    func updateUIView(_ uiView: TouchSurfaceView, context: Context) {}
}
