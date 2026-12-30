import SwiftUI

@main
struct AvixApp: App {
    @Environment(\.scenePhase) private var scenePhase
    @StateObject private var engine = TinyASREngine()
    @State private var shouldStartDictation = false
    @State private var shouldOpenSettings = false

    init() {
        AvixFont.configureUIKitAppearance()
    }

    var body: some Scene {
        WindowGroup {
            ContentView(
                engine: engine,
                shouldStartDictation: $shouldStartDictation,
                shouldOpenSettings: $shouldOpenSettings
            )
            .font(AvixFont.swiftUIFont(size: 16, weight: .regular))
            .environment(\.layoutDirection, .rightToLeft)
            .onOpenURL { url in
                guard url.scheme == SharedConstants.urlScheme else { return }
                if url.host == "dictate" {
                    shouldStartDictation = true
                } else if url.host == "settings" {
                    shouldOpenSettings = true
                }
            }
            .onChange(of: scenePhase) { newPhase in
                engine.handleScenePhaseChange(newPhase)
            }
        }
    }
}
