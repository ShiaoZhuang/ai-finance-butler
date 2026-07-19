import Foundation

struct AgentCategoryContext: Codable, Sendable, Equatable {
    let id: UUID
    let name: String
    let kind: TransactionKind
    let aliases: [String]
}

struct AgentRecentContext: Codable, Sendable, Equatable {
    let id: UUID
    let kind: TransactionKind
    let amount: String
    let title: String
    let categoryName: String
    let occurredAt: String
}

struct AgentContext: Sendable, Equatable {
    let now: Date
    let timeZoneIdentifier: String
    let localeIdentifier: String
    let currencyCode: String
    let categories: [AgentCategoryContext]
    let recent: [AgentRecentContext]
}

struct AgentOperationDTO: Codable, Sendable, Equatable {
    let operationID: String
    let action: AgentAction
    let targetTransactionID: UUID?
    let type: TransactionKind
    let categoryID: UUID?
    let categoryName: String?
    let title: String?
    let merchant: String?
    let amount: String?
    let currency: String?
    let occurredAt: String?
    let note: String?
    let confidence: Double

    enum CodingKeys: String, CodingKey {
        case operationID = "operation_id"
        case action
        case targetTransactionID = "target_transaction_id"
        case type
        case categoryID = "category_id"
        case categoryName = "category_name"
        case title, merchant, amount, currency
        case occurredAt = "occurred_at"
        case note, confidence
    }
}

struct AgentResponseDTO: Codable, Sendable, Equatable {
    let schemaVersion: String
    let intent: AgentIntent
    let assistantMessage: String
    let overallConfidence: Double
    let requiresConfirmation: Bool
    let operations: [AgentOperationDTO]
    let clarificationQuestion: String?
    var rawAPIResponse: String? = nil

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

protocol AIProvider: Sendable {
    func interpret(text: String, context: AgentContext, requestID: UUID) async throws -> AgentResponseDTO
}

enum AIProviderError: LocalizedError, Equatable {
    case missingAPIKey
    case invalidConfiguration
    case transport(String)
    case rejected(Int, rawResponse: String? = nil)
    case emptyContent(rawResponse: String? = nil)
    case malformedResponse(rawResponse: String? = nil)

    var errorDescription: String? {
        switch self {
        case .missingAPIKey: "请先在设置中填写 DeepSeek API Key"
        case .invalidConfiguration: "AI 服务地址或模型配置无效"
        case .transport: "网络连接失败，请稍后重试"
        case .rejected(let code, _): "AI 服务暂时不可用（\(code)）"
        case .emptyContent: "AI 没有返回可用结果，请重试"
        case .malformedResponse: "AI 返回格式无法识别，请重试或手动记账"
        }
    }

    var rawAPIResponse: String? {
        switch self {
        case .rejected(_, let rawResponse), .emptyContent(let rawResponse), .malformedResponse(let rawResponse):
            rawResponse
        default:
            nil
        }
    }
}

enum AgentOutcome {
    case posted(items: [LedgerTransaction], undo: UndoToken)
    case clarified(question: String)
    case needsConfirmation(PendingAgentAction)
    case noAction(message: String)
}

struct PendingAgentAction: Identifiable {
    let id = UUID()
    let response: AgentResponseDTO
    let originalInput: String
    let effectivePrompt: String
    let requestID: UUID
    let summary: String
}

struct UndoToken {
    enum Payload {
        case created([TransactionSnapshot])
        case updated(TransactionSnapshot)
        case deleted(TransactionSnapshot)
    }
    let payload: Payload
}

struct RedoToken {
    let payload: UndoToken.Payload
}

struct TransactionSnapshot {
    let id: UUID
    let draft: TransactionDraft
}
