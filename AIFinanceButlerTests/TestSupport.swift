import Foundation
import SwiftData
@testable import AIFinanceButler

@MainActor
struct TestLedger {
    let container: ModelContainer
    let repository: SwiftDataLedgerRepository
    let settings: AppSettings
    let agent: LedgerAgent

    init() throws {
        container = try ModelContainerFactory.make(inMemory: true)
        repository = SwiftDataLedgerRepository(context: container.mainContext)
        try CategoryCatalog.seedIfNeeded(in: container.mainContext)
        let suite = "AIFinanceButlerTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)
        settings = AppSettings(defaults: defaults)
        settings.providerMode = .demo
        agent = LedgerAgent(repository: repository, settings: settings, keychain: KeychainStore(service: suite))
    }

    func category(_ name: String, kind: TransactionKind = .expense) throws -> LedgerCategory {
        try repository.categories(kind: kind, enabledOnly: true).first { $0.name == name }!
    }
}
