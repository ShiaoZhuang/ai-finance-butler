import SwiftUI
import SwiftData

@main
struct AIFinanceButlerApp: App {
    @State private var environment: AppEnvironment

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
        }
    }
}
