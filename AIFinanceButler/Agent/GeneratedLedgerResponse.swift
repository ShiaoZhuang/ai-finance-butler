import Foundation

/// 只用于生成层的扁平业务类型，不与 SwiftData 模型直接等同。
/// 字段命名与 Prompt V2 / JSON Schema / iOS 27 `@Generable` 对照保持一致。
struct GeneratedLedgerResponse: Codable, Sendable, Equatable {
    let schemaVersion: String?
    let intent: AgentIntent
    let assistantMessage: String?
    let overallConfidence: Double?
    let requiresConfirmation: Bool?
    let operations: [GeneratedLedgerOperation]?
    let clarificationQuestion: String?

    enum CodingKeys: String, CodingKey {
        case schemaVersion = "schema_version"
        case intent
        case assistantMessage = "assistant_message"
        case overallConfidence = "overall_confidence"
        case requiresConfirmation = "requires_confirmation"
        case operations
        case clarificationQuestion = "clarification_question"
    }
}

struct GeneratedLedgerOperation: Codable, Sendable, Equatable {
    let action: AgentAction
    let targetTransactionID: UUID?
    let type: TransactionKind?
    let categoryName: String?
    let title: String?
    let merchant: String?
    let amount: String?
    let currency: String?
    let occurredAt: String?
    let note: String?
    let confidence: Double?

    enum CodingKeys: String, CodingKey {
        case action
        case targetTransactionID = "target_transaction_id"
        case type
        case categoryName = "category_name"
        case title, merchant, amount, currency
        case occurredAt = "occurred_at"
        case note, confidence
    }
}
