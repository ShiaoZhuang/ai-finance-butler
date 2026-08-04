import Foundation

enum GeneratedLedgerMapperError: LocalizedError, Equatable {
    case unsupportedSchemaVersion(String)
    case invalidCategory(String)
    case missingType
    case missingTarget

    var errorDescription: String? {
        switch self {
        case .unsupportedSchemaVersion(let version): "不支持的生成 schema 版本：\(version)"
        case .invalidCategory(let name): "分类「\(name)」不存在、已停用或收支类型不符"
        case .missingType: "账目缺少收支方向"
        case .missingTarget: "修改/删除必须指定目标账目"
        }
    }
}

/// 把生成层的扁平响应映射为业务 DTO。纯函数，不接触 Repository 或 ModelContext。
enum GeneratedLedgerMapper {
    static let schemaVersion = "1.0"

    static func map(_ response: GeneratedLedgerResponse, context: AgentContext) throws -> AgentResponseDTO {
        if let version = response.schemaVersion, version != schemaVersion {
            throw GeneratedLedgerMapperError.unsupportedSchemaVersion(version)
        }
        let operations = try (response.operations ?? []).enumerated().map { index, operation in
            try map(operation, index: index, context: context)
        }
        return AgentResponseDTO(
            schemaVersion: schemaVersion,
            intent: response.intent,
            assistantMessage: response.assistantMessage ?? defaultAssistantMessage(
                intent: response.intent,
                operationCount: operations.count
            ),
            overallConfidence: response.overallConfidence ?? 0.5,
            requiresConfirmation: response.requiresConfirmation ?? false,
            operations: operations,
            clarificationQuestion: response.clarificationQuestion
        )
    }

    static func decode(_ content: String) throws -> GeneratedLedgerResponse {
        try JSONDecoder().decode(GeneratedLedgerResponse.self, from: Data(content.utf8))
    }

    private static func map(
        _ operation: GeneratedLedgerOperation,
        index: Int,
        context: AgentContext
    ) throws -> AgentOperationDTO {
        let type = try resolvedType(for: operation, context: context)
        return AgentOperationDTO(
            operationID: "op_\(index + 1)",
            action: operation.action,
            targetTransactionID: operation.targetTransactionID,
            type: type,
            categoryID: try resolveCategoryID(name: operation.categoryName, type: type, context: context),
            categoryName: operation.categoryName,
            title: operation.title,
            merchant: operation.merchant,
            amount: operation.amount,
            currency: operation.currency ?? "CNY",
            occurredAt: operation.occurredAt ?? isoString(context.now, timeZoneIdentifier: context.timeZoneIdentifier),
            note: operation.note,
            confidence: operation.confidence ?? 0.5
        )
    }

    private static func resolvedType(
        for operation: GeneratedLedgerOperation,
        context: AgentContext
    ) throws -> TransactionKind {
        if let type = operation.type { return type }
        guard operation.action == .delete, let target = operation.targetTransactionID else {
            throw GeneratedLedgerMapperError.missingType
        }
        guard let recent = context.recent.first(where: { $0.id == target }) else {
            throw GeneratedLedgerMapperError.missingTarget
        }
        return recent.kind
    }

    /// 按名称或别名确定性解析分类 UUID；create/update 解析失败直接抛错，不猜测分类。
    private static func resolveCategoryID(
        name: String?,
        type: TransactionKind,
        context: AgentContext
    ) throws -> UUID? {
        guard let name else { return nil }
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let matches = context.categories.filter { category in
            category.name == trimmed || category.aliases.contains(trimmed)
        }.filter { $0.kind == type }
        guard matches.count == 1 else { throw GeneratedLedgerMapperError.invalidCategory(trimmed) }
        return matches[0].id
    }

    private static func defaultAssistantMessage(intent: AgentIntent, operationCount: Int) -> String {
        switch intent {
        case .create: "已识别 \(operationCount) 笔账目"
        case .update: "已识别账目修改"
        case .delete: "将删除 1 笔账目"
        case .clarify: "请补充这笔账的信息"
        case .noAction: "没有可记的账目"
        }
    }

    private static func isoString(_ date: Date, timeZoneIdentifier: String) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        formatter.timeZone = TimeZone(identifier: timeZoneIdentifier) ?? .current
        return formatter.string(from: date)
    }
}
