import Foundation
import SwiftData

@Model
final class LedgerCategory {
    @Attribute(.unique) var id: UUID
    var kindRaw: String
    var name: String
    var symbolName: String
    var colorHex: String
    var isDefault: Bool
    var isEnabled: Bool
    var sortOrder: Int
    var aliases: [String]
    var createdAt: Date
    var updatedAt: Date

    init(
        id: UUID = UUID(),
        kind: TransactionKind,
        name: String,
        symbolName: String,
        colorHex: String,
        isDefault: Bool = false,
        isEnabled: Bool = true,
        sortOrder: Int = 0,
        aliases: [String] = []
    ) {
        self.id = id
        self.kindRaw = kind.rawValue
        self.name = name
        self.symbolName = symbolName
        self.colorHex = colorHex
        self.isDefault = isDefault
        self.isEnabled = isEnabled
        self.sortOrder = sortOrder
        self.aliases = aliases
        self.createdAt = .now
        self.updatedAt = .now
    }

    var kind: TransactionKind {
        get { TransactionKind(rawValue: kindRaw) ?? .expense }
        set { kindRaw = newValue.rawValue }
    }
}

@Model
final class LedgerTransaction {
    @Attribute(.unique) var id: UUID
    var kindRaw: String
    var amountMinor: Int64
    var currencyCode: String
    var occurredAt: Date
    var categoryID: UUID
    var title: String
    var merchant: String?
    var note: String?
    var sourceRaw: String
    var originalInput: String?
    var aiConfidence: Double?
    var clientRequestID: UUID?
    var createdAt: Date
    var updatedAt: Date

    init(
        id: UUID = UUID(),
        kind: TransactionKind,
        amountMinor: Int64,
        currencyCode: String = "CNY",
        occurredAt: Date = .now,
        categoryID: UUID,
        title: String,
        merchant: String? = nil,
        note: String? = nil,
        source: TransactionSource = .manual,
        originalInput: String? = nil,
        aiConfidence: Double? = nil,
        clientRequestID: UUID? = nil
    ) {
        precondition(amountMinor > 0)
        self.id = id
        self.kindRaw = kind.rawValue
        self.amountMinor = amountMinor
        self.currencyCode = currencyCode
        self.occurredAt = occurredAt
        self.categoryID = categoryID
        self.title = title
        self.merchant = merchant
        self.note = note
        self.sourceRaw = source.rawValue
        self.originalInput = originalInput
        self.aiConfidence = aiConfidence
        self.clientRequestID = clientRequestID
        self.createdAt = .now
        self.updatedAt = .now
    }

    var kind: TransactionKind {
        get { TransactionKind(rawValue: kindRaw) ?? .expense }
        set { kindRaw = newValue.rawValue }
    }

    var source: TransactionSource {
        get { TransactionSource(rawValue: sourceRaw) ?? .manual }
        set { sourceRaw = newValue.rawValue }
    }
}

@Model
final class AgentTurn {
    @Attribute(.unique) var id: UUID
    var role: String
    var content: String
    var createdAt: Date
    var expiresAt: Date

    init(id: UUID = UUID(), role: String, content: String, createdAt: Date = .now) {
        self.id = id
        self.role = role
        self.content = content
        self.createdAt = createdAt
        self.expiresAt = Calendar.current.date(byAdding: .hour, value: 72, to: createdAt) ?? createdAt
    }
}

@Model
final class ConversationRecord {
    @Attribute(.unique) var id: UUID
    var originalInput: String
    var assistantMessage: String
    var outcomeRaw: String
    var transactionIDs: [UUID]
    var createdAt: Date
    var updatedAt: Date

    init(
        id: UUID,
        originalInput: String,
        assistantMessage: String,
        outcome: ConversationOutcome,
        transactionIDs: [UUID] = [],
        createdAt: Date = .now
    ) {
        self.id = id
        self.originalInput = originalInput
        self.assistantMessage = assistantMessage
        self.outcomeRaw = outcome.rawValue
        self.transactionIDs = transactionIDs
        self.createdAt = createdAt
        self.updatedAt = createdAt
    }

    var outcome: ConversationOutcome {
        get { ConversationOutcome(rawValue: outcomeRaw) ?? .completed }
        set { outcomeRaw = newValue.rawValue }
    }
}

@Model
final class ConversationDebugPayload {
    @Attribute(.unique) var conversationID: UUID
    var effectivePrompt: String
    var rawAPIResponse: String?
    var createdAt: Date
    var updatedAt: Date

    init(
        conversationID: UUID,
        effectivePrompt: String,
        rawAPIResponse: String?,
        createdAt: Date = .now
    ) {
        self.conversationID = conversationID
        self.effectivePrompt = effectivePrompt
        self.rawAPIResponse = rawAPIResponse
        self.createdAt = createdAt
        self.updatedAt = createdAt
    }
}
