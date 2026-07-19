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
    let providerRegistry: AIProviderRegistry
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
        let createdSettings: AppSettings
        if inMemory {
            let suite = "AIFinanceButler.UITesting"
            let defaults = UserDefaults(suiteName: suite)!
            defaults.removePersistentDomain(forName: suite)
            createdSettings = AppSettings(defaults: defaults)
            createdSettings.providerMode = .demo
        } else {
            createdSettings = AppSettings()
        }
        let createdKeychain = KeychainStore(service: "com.example.aifinancebutler.deepseek")
        let createdProviderRegistry = AIProviderRegistry(registrations: [
            .init(selection: .demo) {
                MockAIProvider()
            },
            .init(selection: .deepSeek) {
                guard let url = URL(string: createdSettings.baseURL), url.scheme == "https" else {
                    throw AIProviderError.invalidConfiguration
                }
                guard let apiKey = try createdKeychain.read(account: "api-key"), !apiKey.isEmpty else {
                    throw AIProviderError.missingAPIKey
                }
                return DeepSeekProvider(configuration: DeepSeekConfiguration(
                    baseURL: url,
                    model: createdSettings.modelName,
                    apiKey: apiKey
                ))
            }
        ])
        container = createdContainer
        repository = createdRepository
        settings = createdSettings
        keychain = createdKeychain
        providerRegistry = createdProviderRegistry
        agent = LedgerAgent(
            repository: createdRepository,
            settings: createdSettings,
            providerRegistry: createdProviderRegistry
        )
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
