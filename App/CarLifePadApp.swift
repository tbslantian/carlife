// SPDX-License-Identifier: AGPL-3.0-only
import SwiftUI

@main
@MainActor
struct CarLifePadApp: App {
    @StateObject private var model = ReceiverModel()
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            ContentView(model: model)
                .preferredColorScheme(.dark)
                .onChange(of: scenePhase) { model.sceneChanged($0) }
        }
    }
}
