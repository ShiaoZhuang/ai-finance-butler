import Foundation
import Observation
import SwiftData

@MainActor
@Observable
final class AppEnvironment {
    let container: ModelContainer
    let repository: SwiftDataLedgerRepository
    let settings: AppSettings
    let keychain: KeychainStore
    let agent: LedgerAgent

    var bootstrapError: String?

    init(inMemory: Bool = false) {
        let createdContainer: ModelContainer
        do {
            createdContainer = try ModelContainerFactory.make(inMemory: inMemory)
        } catch {
            fatalError("无法创建本地账本：\(error.localizedDescription)")
        }
        let createdRepository = SwiftDataLedgerRepository(context: createdContainer.mainContext)
        let createdSettings = AppSettings()
        let createdKeychain = KeychainStore(service: "com.example.aifinancebutler.deepseek")
        container = createdContainer
        repository = createdRepository
        settings = createdSettings
        keychain = createdKeychain
        agent = LedgerAgent(repository: createdRepository, settings: createdSettings, keychain: createdKeychain)
    }

    func bootstrap() {
        do {
            try CategoryCatalog.seedIfNeeded(in: container.mainContext)
            if ProcessInfo.processInfo.arguments.contains("-uiTestDemoData") {
                try DemoData.loadIfEmpty(repository: repository)
            }
        } catch {
            bootstrapError = error.localizedDescription
        }
    }
}
