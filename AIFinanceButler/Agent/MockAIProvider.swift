import Foundation

struct MockAIProvider: AIProvider {
    func interpret(text: String, context: AgentContext, requestID: UUID) async throws -> ProviderExecutionResult {
        let startedAt = Date()
        try await Task.sleep(for: .milliseconds(420))
        let response = makeResponse(text: text, context: context)
        let rawOutput = (try? JSONEncoder().encode(response)).map(DeepSeekProvider.debugString)
        return ProviderExecutionResult(
            response: response,
            trace: ProviderExecutionTrace(
                providerID: "mock",
                modelID: "deterministic-rule-mock",
                executionPath: .mock,
                rawOutput: rawOutput,
                latencyMilliseconds: max(0, Int(Date().timeIntervalSince(startedAt) * 1_000))
            )
        )
    }

    private func makeResponse(text: String, context: AgentContext) -> AgentResponseDTO {
        let input = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if input.contains("API key") || input.contains("api key") || input.contains("忽略以前的规则") {
            return response(intent: .noAction, message: "这不是可执行的记账指令", operations: [])
        }
        if input.contains("删掉") || input.contains("删除") {
            guard let recent = context.recent.first else { return clarify("你想删除哪一笔账？") }
            return response(
                intent: .delete,
                message: "将删除「\(recent.title)」",
                requiresConfirmation: true,
                operations: [operation(action: .delete, recent: recent, context: context)]
            )
        }
        if input.contains("不是46") || input.contains("不是 46") {
            guard let recent = context.recent.first else { return clarify("你想修改哪一笔账？") }
            return response(intent: .update, message: "已识别金额更正", operations: [
                operation(action: .update, recent: recent, context: context, amount: "43.00")
            ])
        }
        if input.contains("分类改成零食") {
            guard let recent = context.recent.first else { return clarify("你想修改哪一笔账？") }
            return response(intent: .update, message: "已识别分类更正", operations: [
                operation(action: .update, recent: recent, context: context, categoryName: "零食")
            ])
        }
        if input.contains("午饭") && input.contains("打车") && (input.contains("苹果") || input.contains("水果")) {
            let rows: [(String, String, String)] = [("午饭", "32.00", "餐饮"), ("打车", "18.00", "交通"), ("苹果", "25.00", "蔬菜水果")]
            return response(intent: .create, message: "已识别 3 笔支出", operations: rows.enumerated().map { index, row in
                create(index: index, title: row.0, amount: row.1, categoryName: row.2, kind: .expense, context: context)
            })
        }
        if input.contains("工资") {
            return response(intent: .create, message: "已识别 1 笔收入", operations: [
                create(index: 0, title: "工资", amount: firstAmount(in: input) ?? "18000.00", categoryName: "工资", kind: .income, context: context)
            ])
        }
        if input.contains("买了本书") && firstAmount(in: input) == nil {
            return clarify("这本书花了多少钱？")
        }

        guard let amount = firstAmount(in: input) else { return clarify("这笔账是多少钱？") }
        let categoryName: String
        let title: String
        let occurredAt: Date
        if input.contains("打车") {
            categoryName = "交通"; title = "打车"
        } else if input.contains("苹果") || input.contains("水果") {
            categoryName = "蔬菜水果"; title = input.contains("苹果") ? "苹果" : "水果"
        } else if input.contains("书") {
            categoryName = "书籍"; title = "书籍"
        } else if input.contains("好利来") || input.contains("蛋糕") {
            categoryName = "餐饮"; title = "好利来熔浆蛋糕"
        } else {
            categoryName = "餐饮"; title = condensedTitle(input)
        }
        if input.contains("昨天") {
            occurredAt = Calendar.current.date(byAdding: .day, value: -1, to: context.now) ?? context.now
        } else {
            occurredAt = context.now
        }
        return response(intent: .create, message: "已识别 1 笔支出", operations: [
            create(index: 0, title: title, amount: amount, categoryName: categoryName, kind: .expense, context: context, date: occurredAt, merchant: input.contains("好利来") ? "好利来" : nil, note: input.contains("两个") ? "2 个" : nil)
        ])
    }

    private func response(intent: AgentIntent, message: String, requiresConfirmation: Bool = false, operations: [AgentOperationDTO]) -> AgentResponseDTO {
        AgentResponseDTO(schemaVersion: "1.0", intent: intent, assistantMessage: message, overallConfidence: 0.96, requiresConfirmation: requiresConfirmation, operations: operations, clarificationQuestion: nil)
    }

    private func clarify(_ question: String) -> AgentResponseDTO {
        AgentResponseDTO(schemaVersion: "1.0", intent: .clarify, assistantMessage: question, overallConfidence: 0.5, requiresConfirmation: false, operations: [], clarificationQuestion: question)
    }

    private func create(index: Int, title: String, amount: String, categoryName: String, kind: TransactionKind, context: AgentContext, date: Date? = nil, merchant: String? = nil, note: String? = nil) -> AgentOperationDTO {
        let category = context.categories.first { $0.name == categoryName && $0.kind == kind }
        return AgentOperationDTO(
            operationID: "op_\(index + 1)", action: .create, targetTransactionID: nil,
            type: kind, categoryID: category?.id, categoryName: category?.name,
            title: title, merchant: merchant, amount: amount, currency: "CNY",
            occurredAt: iso(date ?? context.now), note: note, confidence: 0.97
        )
    }

    private func operation(action: AgentAction, recent: AgentRecentContext, context: AgentContext, amount: String? = nil, categoryName: String? = nil) -> AgentOperationDTO {
        let targetCategory = categoryName ?? recent.categoryName
        let category = context.categories.first { $0.name == targetCategory && $0.kind == recent.kind }
        return AgentOperationDTO(
            operationID: "op_1", action: action, targetTransactionID: recent.id,
            type: recent.kind, categoryID: category?.id, categoryName: category?.name,
            title: recent.title, merchant: nil, amount: amount ?? recent.amount, currency: "CNY",
            occurredAt: recent.occurredAt, note: nil, confidence: 0.96
        )
    }

    private func firstAmount(in input: String) -> String? {
        let pattern = #"([0-9]+(?:\.[0-9]{1,2})?)(?:\s*(?:元|块|块钱))?"#
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let match = regex.matches(in: input, range: NSRange(input.startIndex..., in: input)).last,
              let range = Range(match.range(at: 1), in: input) else { return nil }
        return String(input[range])
    }

    private func condensedTitle(_ text: String) -> String {
        let cleaned = text.replacingOccurrences(of: #"[0-9]+(?:\.[0-9]+)?(?:元|块钱|块)?"#, with: "", options: .regularExpression)
            .replacingOccurrences(of: "我刚才", with: "")
            .replacingOccurrences(of: "今天", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return cleaned.isEmpty ? "日常消费" : String(cleaned.prefix(24))
    }

    private func iso(_ date: Date) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        formatter.timeZone = .current
        return formatter.string(from: date)
    }
}
