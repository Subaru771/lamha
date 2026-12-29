import SwiftUI

@main struct LamhaApp: App {
    @State private var model = AppModel()
    @Environment(\.scenePhase) private var phase
    var body: some Scene {
        WindowGroup {
            ZStack {
                if model.camera == nil { SignInView().transition(.opacity.combined(with: .scale(scale: 1.03))) }
                else { LiveScreen().transition(.opacity) }
            }
            .animation(.smooth(duration: 0.5), value: model.camera == nil)
            .environment(model)
            .tint(Look.accent)
        }
        .onChange(of: phase, initial: true) { _, p in
            if p == .active { model.wake() } else if p == .background { model.sleep() }
        }
    }
}
