import Foundation

@MainActor
final class LedgerAgent {
    private let repository: SwiftDataLedgerRepository
    private let settings: AppSettings
    private let keychain: KeychainStore

    init(repository: SwiftDataLedgerRepository, settings: AppSettings, keychain: KeychainStore) {
        self.repository = repository
        self.settings = settings
        self.keychain = keychain
    }

    func submit(
        _ text: String,
        displayInput: String? = nil,
        requestID: UUID = UUID(),
        now: Date = .now
    ) async throws -> AgentOutcome {
        let normalized = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let recordedInput = displayInput?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty ?? normalized
        guard !normalized.isEmpty else { return .noAction(message: "先说说刚刚发生了什么") }
        if try repository.contains(requestID: requestID) {
            return .noAction(message: "这条请求已经记过账了")
        }
        var capturedRawAPIResponse: String?
        do {
            let context = try AgentContextBuilder(repository: repository).build(now: now)
            let provider = try makeProvider()
            let response = try await provider.interpret(text: normalized, context: context, requestID: requestID)
            capturedRawAPIResponse = response.rawAPIResponse
            if response.intent == .clarify {
                let question = response.clarificationQuestion ?? "请补充这笔账的金额"
                try? retainConversation(
                    requestID,
                    input: recordedInput,
                    effectivePrompt: normalized,
                    message: question,
                    outcome: .clarified,
                    rawAPIResponse: response.rawAPIResponse
                )
                return .clarified(question: question)
            }
            if response.intent == .noAction {
                try? retainConversation(
                    requestID,
                    input: recordedInput,
                    effectivePrompt: normalized,
                    message: response.assistantMessage,
                    outcome: .noAction,
                    rawAPIResponse: response.rawAPIResponse
                )
                return .noAction(message: response.assistantMessage)
            }

            let validator = AgentValidator(repository: repository)
            let validated = try validator.validate(response, originalInput: recordedInput, requestID: requestID, now: now)
            let requiresConfirmation = response.requiresConfirmation
                || response.intent == .delete
                || !settings.automaticPosting
                || response.overallConfidence < 0.75
            if requiresConfirmation {
                try? retainConversation(
                    requestID,
                    input: recordedInput,
                    effectivePrompt: normalized,
                    message: response.assistantMessage,
                    outcome: .pending,
                    rawAPIResponse: response.rawAPIResponse
                )
                return .needsConfirmation(PendingAgentAction(
                    response: response,
                    originalInput: recordedInput,
                    effectivePrompt: normalized,
                    requestID: requestID,
                    summary: response.assistantMessage
                ))
            }
            let outcome = try execute(validated, requestID: requestID)
            try? retainConversation(
                requestID,
                input: recordedInput,
                effectivePrompt: normalized,
                message: response.assistantMessage,
                outcome: .completed,
                transactionIDs: createdTransactionIDs(in: outcome),
                rawAPIResponse: response.rawAPIResponse
            )
            return outcome
        } catch {
            try? retainConversation(
                requestID,
                input: recordedInput,
                effectivePrompt: normalized,
                message: error.localizedDescription,
                outcome: .failed,
                rawAPIResponse: (error as? AIProviderError)?.rawAPIResponse ?? capturedRawAPIResponse
            )
            throw error
        }
    }

    func confirm(_ pending: PendingAgentAction, now: Date = .now) throws -> AgentOutcome {
        let validated = try AgentValidator(repository: repository).validate(
            pending.response,
            originalInput: pending.originalInput,
            requestID: pending.requestID,
            now: now
        )
        let outcome = try execute(validated, requestID: pending.requestID)
        try? retainConversation(
            pending.requestID,
            input: pending.originalInput,
            effectivePrompt: pending.effectivePrompt,
            message: pending.response.assistantMessage,
            outcome: .completed,
            transactionIDs: createdTransactionIDs(in: outcome),
            rawAPIResponse: pending.response.rawAPIResponse
        )
        return outcome
    }

    func undo(_ token: UndoToken) throws -> RedoToken {
        switch token.payload {
        case .created(let snapshots):
            for snapshot in snapshots where (try repository.transaction(id: snapshot.id)) != nil {
                try repository.delete(id: snapshot.id)
            }
            return RedoToken(payload: .created(snapshots))
        case .updated(let snapshot):
            guard let current = try repository.transaction(id: snapshot.id) else {
                throw LedgerRepositoryError.transactionNotFound
            }
            let redoSnapshot = self.snapshot(current)
            _ = try repository.update(id: snapshot.id, with: snapshot.draft)
            return RedoToken(payload: .updated(redoSnapshot))
        case .deleted(let snapshot):
            _ = try repository.insert([snapshot.draft], requestID: nil)
            return RedoToken(payload: .deleted(snapshot))
        }
    }

    func redo(_ token: RedoToken) throws -> UndoToken {
        switch token.payload {
        case .created(let snapshots):
            let items = try repository.insert(snapshots.map(\.draft), requestID: nil)
            return UndoToken(payload: .created(items.map(snapshot)))
        case .updated(let snapshot):
            guard let current = try repository.transaction(id: snapshot.id) else {
                throw LedgerRepositoryError.transactionNotFound
            }
            let undoSnapshot = self.snapshot(current)
            _ = try repository.update(id: snapshot.id, with: snapshot.draft)
            return UndoToken(payload: .updated(undoSnapshot))
        case .deleted(let snapshot):
            guard let current = try repository.transaction(id: snapshot.id) else {
                throw LedgerRepositoryError.transactionNotFound
            }
            let undoSnapshot = self.snapshot(current)
            try repository.delete(id: snapshot.id)
            return UndoToken(payload: .deleted(undoSnapshot))
        }
    }

    private func execute(_ operations: [ValidatedOperation], requestID: UUID) throws -> AgentOutcome {
        let creates = operations.filter { $0.dto.action == .create }
        if creates.count == operations.count {
            let drafts = creates.compactMap(\.draft).map(applyingPrivacy)
            let items = try repository.insert(drafts, requestID: requestID)
            return .posted(items: items, undo: UndoToken(payload: .created(items.map(snapshot))))
        }

        guard operations.count == 1, let operation = operations.first else {
            throw AgentValidationError.needsClarification("修改或删除一次只能处理一笔账")
        }
        switch operation.dto.action {
        case .create:
            throw AgentValidationError.missingField("操作")
        case .update:
            guard let target = operation.dto.targetTransactionID,
                  let current = try repository.transaction(id: target),
                  let draft = operation.draft else { throw AgentValidationError.invalidTarget }
            let old = snapshot(current)
            let item = try repository.update(id: target, with: applyingPrivacy(draft))
            return .posted(items: [item], undo: UndoToken(payload: .updated(old)))
        case .delete:
            guard let target = operation.dto.targetTransactionID,
                  let current = try repository.transaction(id: target) else { throw AgentValidationError.invalidTarget }
            let old = snapshot(current)
            try repository.delete(id: target)
            return .posted(items: [], undo: UndoToken(payload: .deleted(old)))
        }
    }

    private func applyingPrivacy(_ input: TransactionDraft) -> TransactionDraft {
        var draft = input
        if !settings.retainOriginalInput { draft.originalInput = nil }
        return draft
    }

    private func snapshot(_ item: LedgerTransaction) -> TransactionSnapshot {
        TransactionSnapshot(id: item.id, draft: TransactionDraft(
            id: item.id,
            kind: item.kind,
            amountMinor: item.amountMinor,
            currencyCode: item.currencyCode,
            occurredAt: item.occurredAt,
            categoryID: item.categoryID,
            title: item.title,
            merchant: item.merchant,
            note: item.note,
            source: item.source,
            originalInput: item.originalInput,
            aiConfidence: item.aiConfidence,
            clientRequestID: item.clientRequestID
        ))
    }

    private func createdTransactionIDs(in outcome: AgentOutcome) -> [UUID] {
        guard case .posted(_, let undo) = outcome,
              case .created(let snapshots) = undo.payload else { return [] }
        return snapshots.map(\.id)
    }

    private func retainConversation(
        _ id: UUID,
        input: String,
        effectivePrompt: String,
        message: String,
        outcome: ConversationOutcome,
        transactionIDs: [UUID] = [],
        rawAPIResponse: String? = nil
    ) throws {
        guard settings.retainOriginalInput else { return }
        try repository.upsertConversation(
            id: id,
            originalInput: input,
            effectivePrompt: effectivePrompt,
            assistantMessage: message,
            outcome: outcome,
            transactionIDs: transactionIDs,
            rawAPIResponse: rawAPIResponse
        )
    }

    private func makeProvider() throws -> any AIProvider {
        if settings.providerMode == .demo { return MockAIProvider() }
        guard let url = URL(string: settings.baseURL), url.scheme == "https" else {
            throw AIProviderError.invalidConfiguration
        }
        guard let apiKey = try keychain.read(account: "api-key"), !apiKey.isEmpty else {
            throw AIProviderError.missingAPIKey
        }
        return DeepSeekProvider(configuration: DeepSeekConfiguration(
            baseURL: url,
            model: settings.modelName,
            apiKey: apiKey
        ))
    }
}

private extension String {
    var nilIfEmpty: String? { isEmpty ? nil : self }
}
