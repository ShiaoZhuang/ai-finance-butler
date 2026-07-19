import Foundation
import SwiftData

struct TransactionDraft: Sendable, Equatable {
    var id = UUID()
    var kind: TransactionKind
    var amountMinor: Int64
    var currencyCode = "CNY"
    var occurredAt: Date
    var categoryID: UUID
    var title: String
    var merchant: String?
    var note: String?
    var source: TransactionSource
    var originalInput: String?
    var aiConfidence: Double?
    var clientRequestID: UUID?
}

struct LedgerSummary: Equatable {
    var expenseMinor: Int64 = 0
    var incomeMinor: Int64 = 0
    var balanceMinor: Int64 { incomeMinor - expenseMinor }
}

struct RawAPIResponseStorage: Equatable {
    var recordCount: Int = 0
    var bytes: Int64 = 0
}

enum LedgerRepositoryError: LocalizedError, Equatable {
    case invalidAmount
    case categoryUnavailable
    case categoryKindMismatch
    case duplicateRequest
    case transactionNotFound

    var errorDescription: String? {
        switch self {
        case .invalidAmount: "金额必须大于 0"
        case .categoryUnavailable: "所选分类已停用，请重新选择"
        case .categoryKindMismatch: "分类与收支类型不匹配"
        case .duplicateRequest: "这条请求已经记过账了"
        case .transactionNotFound: "没有找到要修改的账目"
        }
    }
}

@MainActor
protocol TransactionRepository {
    func transactions(in window: MonthWindow) throws -> [LedgerTransaction]
    func recent(limit: Int) throws -> [LedgerTransaction]
    func transaction(id: UUID) throws -> LedgerTransaction?
    func contains(requestID: UUID) throws -> Bool
    func insert(_ drafts: [TransactionDraft], requestID: UUID?) throws -> [LedgerTransaction]
    func update(id: UUID, with draft: TransactionDraft) throws -> LedgerTransaction
    func delete(id: UUID) throws
    func summary(in window: MonthWindow) throws -> LedgerSummary
}

@MainActor
protocol CategoryRepository {
    func categories(kind: TransactionKind?, enabledOnly: Bool) throws -> [LedgerCategory]
    func category(id: UUID) throws -> LedgerCategory?
    func save(_ category: LedgerCategory) throws
}

@MainActor
final class SwiftDataLedgerRepository: TransactionRepository, CategoryRepository {
    let context: ModelContext

    init(context: ModelContext) {
        self.context = context
    }

    func categories(kind: TransactionKind? = nil, enabledOnly: Bool = false) throws -> [LedgerCategory] {
        var descriptor = FetchDescriptor<LedgerCategory>(sortBy: [SortDescriptor(\.sortOrder), SortDescriptor(\.name)])
        descriptor.fetchLimit = 500
        return try context.fetch(descriptor).filter { item in
            (!enabledOnly || item.isEnabled) && (kind == nil || item.kind == kind)
        }
    }

    func category(id: UUID) throws -> LedgerCategory? {
        var descriptor = FetchDescriptor<LedgerCategory>(predicate: #Predicate { $0.id == id })
        descriptor.fetchLimit = 1
        return try context.fetch(descriptor).first
    }

    func save(_ category: LedgerCategory) throws {
        category.updatedAt = .now
        if category.modelContext == nil { context.insert(category) }
        try context.save()
    }

    func transactions(in window: MonthWindow) throws -> [LedgerTransaction] {
        let start = window.start
        let end = window.end
        var descriptor = FetchDescriptor<LedgerTransaction>(
            predicate: #Predicate { $0.occurredAt >= start && $0.occurredAt < end },
            sortBy: [SortDescriptor(\.occurredAt, order: .reverse), SortDescriptor(\.createdAt, order: .reverse)]
        )
        descriptor.fetchLimit = 10_000
        return try context.fetch(descriptor)
    }

    func recent(limit: Int) throws -> [LedgerTransaction] {
        var descriptor = FetchDescriptor<LedgerTransaction>(sortBy: [SortDescriptor(\.occurredAt, order: .reverse)])
        descriptor.fetchLimit = max(0, limit)
        return try context.fetch(descriptor)
    }

    func transaction(id: UUID) throws -> LedgerTransaction? {
        var descriptor = FetchDescriptor<LedgerTransaction>(predicate: #Predicate { $0.id == id })
        descriptor.fetchLimit = 1
        return try context.fetch(descriptor).first
    }

    func contains(requestID: UUID) throws -> Bool {
        var descriptor = FetchDescriptor<LedgerTransaction>(predicate: #Predicate { $0.clientRequestID == requestID })
        descriptor.fetchLimit = 1
        return try !context.fetch(descriptor).isEmpty
    }

    func insert(_ drafts: [TransactionDraft], requestID: UUID?) throws -> [LedgerTransaction] {
        guard !drafts.isEmpty else { return [] }
        if let requestID, try contains(requestID: requestID) { throw LedgerRepositoryError.duplicateRequest }

        for draft in drafts {
            try validate(draft)
        }
        let inserted = drafts.map { draft in
            LedgerTransaction(
                id: draft.id,
                kind: draft.kind,
                amountMinor: draft.amountMinor,
                currencyCode: draft.currencyCode,
                occurredAt: draft.occurredAt,
                categoryID: draft.categoryID,
                title: draft.title,
                merchant: draft.merchant,
                note: draft.note,
                source: draft.source,
                originalInput: draft.originalInput,
                aiConfidence: draft.aiConfidence,
                clientRequestID: requestID ?? draft.clientRequestID
            )
        }
        inserted.forEach(context.insert)
        do {
            try context.save()
            return inserted
        } catch {
            context.rollback()
            throw error
        }
    }

    func update(id: UUID, with draft: TransactionDraft) throws -> LedgerTransaction {
        guard let item = try transaction(id: id) else { throw LedgerRepositoryError.transactionNotFound }
        try validate(draft)
        item.kind = draft.kind
        item.amountMinor = draft.amountMinor
        item.currencyCode = draft.currencyCode
        item.occurredAt = draft.occurredAt
        item.categoryID = draft.categoryID
        item.title = draft.title
        item.merchant = draft.merchant
        item.note = draft.note
        item.source = draft.source
        item.originalInput = draft.originalInput
        item.aiConfidence = draft.aiConfidence
        item.clientRequestID = draft.clientRequestID
        item.updatedAt = .now
        try context.save()
        return item
    }

    func delete(id: UUID) throws {
        guard let item = try transaction(id: id) else { throw LedgerRepositoryError.transactionNotFound }
        context.delete(item)
        try context.save()
    }

    func summary(in window: MonthWindow) throws -> LedgerSummary {
        try transactions(in: window).reduce(into: LedgerSummary()) { result, item in
            if item.kind == .expense { result.expenseMinor += item.amountMinor }
            else { result.incomeMinor += item.amountMinor }
        }
    }

    func conversation(id: UUID) throws -> ConversationRecord? {
        var descriptor = FetchDescriptor<ConversationRecord>(predicate: #Predicate { $0.id == id })
        descriptor.fetchLimit = 1
        return try context.fetch(descriptor).first
    }

    func conversationDebugPayload(id: UUID) throws -> ConversationDebugPayload? {
        var descriptor = FetchDescriptor<ConversationDebugPayload>(predicate: #Predicate { $0.conversationID == id })
        descriptor.fetchLimit = 1
        return try context.fetch(descriptor).first
    }

    func rawAPIResponseStorage() throws -> RawAPIResponseStorage {
        let payloads = try context.fetch(FetchDescriptor<ConversationDebugPayload>())
        return payloads.reduce(into: RawAPIResponseStorage()) { result, payload in
            guard let response = payload.rawAPIResponse, !response.isEmpty else { return }
            result.recordCount += 1
            result.bytes += Int64(response.utf8.count)
        }
    }

    @discardableResult
    func clearRawAPIResponses() throws -> RawAPIResponseStorage {
        let payloads = try context.fetch(FetchDescriptor<ConversationDebugPayload>())
        var cleared = RawAPIResponseStorage()
        for payload in payloads {
            guard let response = payload.rawAPIResponse, !response.isEmpty else { continue }
            cleared.recordCount += 1
            cleared.bytes += Int64(response.utf8.count)
            payload.rawAPIResponse = nil
            payload.updatedAt = .now
        }
        guard cleared.recordCount > 0 else { return cleared }
        do {
            try context.save()
            return cleared
        } catch {
            context.rollback()
            throw error
        }
    }

    func upsertConversation(
        id: UUID,
        originalInput: String,
        effectivePrompt: String,
        assistantMessage: String,
        outcome: ConversationOutcome,
        transactionIDs: [UUID],
        rawAPIResponse: String?
    ) throws {
        if let record = try conversation(id: id) {
            record.originalInput = originalInput
            record.assistantMessage = assistantMessage
            record.outcome = outcome
            record.transactionIDs = transactionIDs
            record.updatedAt = .now
        } else {
            context.insert(ConversationRecord(
                id: id,
                originalInput: originalInput,
                assistantMessage: assistantMessage,
                outcome: outcome,
                transactionIDs: transactionIDs
            ))
        }
        if let payload = try conversationDebugPayload(id: id) {
            payload.effectivePrompt = effectivePrompt
            if let rawAPIResponse { payload.rawAPIResponse = rawAPIResponse }
            payload.updatedAt = .now
        } else {
            context.insert(ConversationDebugPayload(
                conversationID: id,
                effectivePrompt: effectivePrompt,
                rawAPIResponse: rawAPIResponse
            ))
        }
        try context.save()
    }

    func deleteConversation(id: UUID, deleteTransactions: Bool) throws {
        guard let record = try conversation(id: id) else { return }
        if deleteTransactions {
            for transactionID in record.transactionIDs {
                if let item = try transaction(id: transactionID) {
                    context.delete(item)
                }
            }
        }
        if let payload = try conversationDebugPayload(id: id) {
            context.delete(payload)
        }
        context.delete(record)
        do {
            try context.save()
        } catch {
            context.rollback()
            throw error
        }
    }

    func backfillConversationRecords() throws {
        let transactions = try context.fetch(FetchDescriptor<LedgerTransaction>())
            .filter { $0.originalInput?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false }
        let grouped = Dictionary(grouping: transactions) { $0.clientRequestID ?? $0.id }
        var insertedAny = false

        for (id, items) in grouped {
            guard try conversation(id: id) == nil,
                  let input = items.first?.originalInput else { continue }
            let ordered = items.sorted { $0.createdAt < $1.createdAt }
            let titles = ordered.map(\.title).joined(separator: "、")
            let message = ordered.count == 1 ? "已录入：\(titles)" : "已录入 \(ordered.count) 笔明细：\(titles)"
            context.insert(ConversationRecord(
                id: id,
                originalInput: input,
                assistantMessage: message,
                outcome: .completed,
                transactionIDs: ordered.map(\.id),
                createdAt: ordered.first?.createdAt ?? .now
            ))
            insertedAny = true
        }

        if insertedAny { try context.save() }
    }

    private func validate(_ draft: TransactionDraft) throws {
        guard draft.amountMinor > 0 else { throw LedgerRepositoryError.invalidAmount }
        guard let category = try category(id: draft.categoryID), category.isEnabled else {
            throw LedgerRepositoryError.categoryUnavailable
        }
        guard category.kind == draft.kind else { throw LedgerRepositoryError.categoryKindMismatch }
    }
}
