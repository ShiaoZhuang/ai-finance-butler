import Foundation
import SwiftData

enum ModelContainerFactory {
    static func make(inMemory: Bool = false) throws -> ModelContainer {
        let schema = Schema(versionedSchema: LedgerSchemaV3.self)
        let configuration = ModelConfiguration(
            "AIFinanceButler",
            schema: schema,
            isStoredInMemoryOnly: inMemory
        )
        return try ModelContainer(
            for: schema,
            migrationPlan: LedgerMigrationPlan.self,
            configurations: configuration
        )
    }
}
