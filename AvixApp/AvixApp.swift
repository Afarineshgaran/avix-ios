import SwiftUI

@main
struct AvixApp: App {
    @StateObject private var engine = TinyASREngine()
    @State private var shouldStartDictation = false

    init() {
        AvixFont.configureUIKitAppearance()
    }

    var body: some Scene {
        WindowGroup {
            ContentView(engine: engine, shouldStartDictation: $shouldStartDictation)
                .font(AvixFont.swiftUIFont(size: 16, weight: .regular))
                .environment(\.layoutDirection, .rightToLeft)
                .onOpenURL { url in
                    if url.scheme == SharedConstants.urlScheme && url.host == "dictate" {
                        shouldStartDictation = true
                    }
                }
        }
    }
}
