import Foundation

enum AgentValidationError: LocalizedError, Equatable {
    case schema
    case missingField(String)
    case invalidCategory
    case invalidDate
    case futureDate
    case invalidTarget
    case needsClarification(String)

    var errorDescription: String? {
        switch self {
        case .schema: "AI 协议版本不受支持"
        case .missingField(let field): "AI 结果缺少\(field)"
        case .invalidCategory: "AI 选择了无效或类型不符的分类"
        case .invalidDate: "AI 返回的日期无法识别"
        case .futureDate: "账目时间意外落在未来，请确认"
        case .invalidTarget: "没有找到 AI 要修改的账目"
        case .needsClarification(let message): message
        }
    }
}

struct ValidatedOperation {
    let dto: AgentOperationDTO
    let draft: TransactionDraft?
}

@MainActor
struct AgentValidator {
    let repository: SwiftDataLedgerRepository

    func validate(_ response: AgentResponseDTO, originalInput: String, requestID: UUID, now: Date) throws -> [ValidatedOperation] {
        guard response.schemaVersion == PromptBuilder.schemaVersion else { throw AgentValidationError.schema }
        if response.intent == .clarify {
            throw AgentValidationError.needsClarification(response.clarificationQuestion ?? "请补充金额和分类")
        }
        var result: [ValidatedOperation] = []
        for operation in response.operations {
            switch operation.action {
            case .create, .update:
                guard let categoryID = operation.categoryID,
                      let category = try repository.category(id: categoryID),
                      category.isEnabled,
                      category.kind == operation.type else { throw AgentValidationError.invalidCategory }
                guard let amount = operation.amount else { throw AgentValidationError.missingField("金额") }
                let minor = try MoneyCodec.minorUnits(from: amount)
                guard let title = operation.title?.trimmingCharacters(in: .whitespacesAndNewlines), !title.isEmpty else {
                    throw AgentValidationError.missingField("标题")
                }
                guard let dateText = operation.occurredAt, let date = Self.parseISO8601(dateText) else {
                    throw AgentValidationError.invalidDate
                }
                if date > now.addingTimeInterval(5 * 60) { throw AgentValidationError.futureDate }
                if operation.action == .update {
                    guard let target = operation.targetTransactionID, try repository.transaction(id: target) != nil else {
                        throw AgentValidationError.invalidTarget
                    }
                }
                let draft = TransactionDraft(
                    kind: operation.type,
                    amountMinor: minor,
                    currencyCode: operation.currency ?? "CNY",
                    occurredAt: date,
                    categoryID: categoryID,
                    title: title,
                    merchant: operation.merchant,
                    note: operation.note,
                    source: .ai,
                    originalInput: originalInput,
                    aiConfidence: operation.confidence,
                    clientRequestID: requestID
                )
                result.append(ValidatedOperation(dto: operation, draft: draft))
            case .delete:
                guard let target = operation.targetTransactionID, try repository.transaction(id: target) != nil else {
                    throw AgentValidationError.invalidTarget
                }
                result.append(ValidatedOperation(dto: operation, draft: nil))
            }
        }
        return result
    }

    static func parseISO8601(_ text: String) -> Date? {
        let precise = ISO8601DateFormatter()
        precise.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let value = precise.date(from: text) { return value }
        let basic = ISO8601DateFormatter()
        basic.formatOptions = [.withInternetDateTime]
        return basic.date(from: text)
    }
}
