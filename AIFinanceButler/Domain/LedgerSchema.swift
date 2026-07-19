import SwiftData

enum LedgerSchemaV1: VersionedSchema {
    static var versionIdentifier = Schema.Version(1, 0, 0)
    static var models: [any PersistentModel.Type] {
        [LedgerCategory.self, LedgerTransaction.self, AgentTurn.self]
    }
}

enum LedgerSchemaV2: VersionedSchema {
    static var versionIdentifier = Schema.Version(2, 0, 0)
    static var models: [any PersistentModel.Type] {
        [LedgerCategory.self, LedgerTransaction.self, AgentTurn.self, ConversationRecord.self]
    }
}

enum LedgerSchemaV3: VersionedSchema {
    static var versionIdentifier = Schema.Version(3, 0, 0)
    static var models: [any PersistentModel.Type] {
        [LedgerCategory.self, LedgerTransaction.self, AgentTurn.self, ConversationRecord.self, ConversationDebugPayload.self]
    }
}

enum LedgerMigrationPlan: SchemaMigrationPlan {
    static var schemas: [any VersionedSchema.Type] { [LedgerSchemaV1.self, LedgerSchemaV2.self, LedgerSchemaV3.self] }
    static var stages: [MigrationStage] {
        [
            .lightweight(fromVersion: LedgerSchemaV1.self, toVersion: LedgerSchemaV2.self),
            .lightweight(fromVersion: LedgerSchemaV2.self, toVersion: LedgerSchemaV3.self)
        ]
    }
}
