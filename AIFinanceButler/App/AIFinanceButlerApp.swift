import SwiftUI
import SwiftData
import UIKit

@main
struct AIFinanceButlerApp: App {
    @State private var environment: AppEnvironment
    @Environment(\.scenePhase) private var scenePhase

    init() {
        let inMemory = ProcessInfo.processInfo.arguments.contains("-uiTesting")
        _environment = State(initialValue: AppEnvironment(inMemory: inMemory))
    }

    var body: some Scene {
        WindowGroup {
            RootTabView()
                .environment(environment)
                .modelContainer(environment.container)
                .task { environment.bootstrap() }
                // 内存警告与退到后台时卸载本地模型，降低 jetsam/闪退风险。
                .onReceive(
                    NotificationCenter.default.publisher(
                        for: UIApplication.didReceiveMemoryWarningNotification
                    )
                ) { _ in
                    Task { await environment.runtime.unload() }
                }
        }
        .onChange(of: scenePhase) { _, phase in
            guard phase != .active else { return }
            Task { await environment.runtime.unload() }
        }
    }
}
