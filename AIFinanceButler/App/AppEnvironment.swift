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
    let localModelStore: LocalModelStore
    let localModelManager: LocalModelManager
    let runtime: LocalRuntimeCoordinator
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
        let createdLocalModelStore: LocalModelStore
        do {
            if inMemory {
                let root = FileManager.default.temporaryDirectory
                    .appendingPathComponent("AIFinanceButler-\(UUID().uuidString)", isDirectory: true)
                createdLocalModelStore = try LocalModelStore(
                    installedRoot: root.appendingPathComponent("LocalModels", isDirectory: true),
                    stagingRoot: root.appendingPathComponent("ModelStaging", isDirectory: true)
                )
            } else {
                createdLocalModelStore = try LocalModelStore()
            }
        } catch {
            fatalError("无法创建本地模型目录：\(error.localizedDescription)")
        }
        let createdLocalRuntime = LocalRuntimeCoordinator(store: createdLocalModelStore)
        let createdLocalModelManager = LocalModelManager(
            store: createdLocalModelStore,
            prepareForDeletion: { manifest in
                await createdLocalRuntime.prepareForDeletion(manifest)
            }
        )
        let createdKeychain = KeychainStore(service: "com.example.aifinancebutler.deepseek")
        let createdProviderRegistry = AIProviderRegistry(registrations: [
            .init(selection: .demo) {
                MockAIProvider()
            },
            .init(
                selection: .localQwen,
                isAvailable: {
                    (try? createdLocalModelStore.installedModel(for: .qwen35TwoBMLX4Bit)) != nil
                }
            ) {
                guard (try? createdLocalModelStore.installedModel(for: .qwen35TwoBMLX4Bit)) != nil else {
                    throw AIProviderError.localUnavailable("本地模型未安装，请先在 AI 设置中下载 Qwen 模型")
                }
                return QwenLocalProvider(manifest: .qwen35TwoBMLX4Bit, runtime: createdLocalRuntime)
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
        localModelStore = createdLocalModelStore
        localModelManager = createdLocalModelManager
        providerRegistry = createdProviderRegistry
        runtime = createdLocalRuntime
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
