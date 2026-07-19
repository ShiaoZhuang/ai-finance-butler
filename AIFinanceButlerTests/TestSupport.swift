import Foundation
import SwiftData
@testable import AIFinanceButler

@MainActor
struct TestLedger {
    let container: ModelContainer
    let repository: SwiftDataLedgerRepository
    let settings: AppSettings
    let providerRegistry: AIProviderRegistry
    let agent: LedgerAgent

    init(
        providerMode: ProviderSelection = .demo,
        registrations: [AIProviderRegistry.Registration]? = nil
    ) throws {
        container = try ModelContainerFactory.make(inMemory: true)
        repository = SwiftDataLedgerRepository(context: container.mainContext)
        try CategoryCatalog.seedIfNeeded(in: container.mainContext)
        let suite = "AIFinanceButlerTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)
        settings = AppSettings(defaults: defaults)
        settings.providerMode = providerMode
        providerRegistry = AIProviderRegistry(registrations: registrations ?? [
            .init(selection: .demo) { MockAIProvider() }
        ])
        agent = LedgerAgent(repository: repository, settings: settings, providerRegistry: providerRegistry)
    }

    func category(_ name: String, kind: TransactionKind = .expense) throws -> LedgerCategory {
        try repository.categories(kind: kind, enabledOnly: true).first { $0.name == name }!
    }
}
