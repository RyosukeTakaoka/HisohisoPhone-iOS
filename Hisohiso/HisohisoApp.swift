import SwiftUI

@main
struct HisohisoApp: App {
    @StateObject private var call = CallManager()
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            Group {
                if call.inRoom {
                    RoomView()
                } else {
                    SetupView()
                }
            }
            .environmentObject(call)
            .preferredColorScheme(.dark)   // 暗い部屋で目立たないように
            .onChange(of: scenePhase) {
                if scenePhase == .active { call.becameActive() }
            }
        }
    }
}
