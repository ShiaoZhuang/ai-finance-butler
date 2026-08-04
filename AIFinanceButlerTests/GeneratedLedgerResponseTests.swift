import XCTest
@testable import AIFinanceButler

@MainActor
final class GeneratedLedgerResponseTests: XCTestCase {
    // MARK: - Fixtures

    private func makeContext() -> AgentContext {
        AgentContext(
            now: Date(timeIntervalSince1970: 1_800_000_000),
            timeZoneIdentifier: "Asia/Shanghai",
            localeIdentifier: "zh_CN",
            currencyCode: "CNY",
            categories: [
                AgentCategoryContext(id: UUID(uuidString: "A1F10000-0000-4000-8000-000000000001")!, name: "餐饮", kind: .expense, aliases: ["吃饭", "午饭"]),
                AgentCategoryContext(id: UUID(uuidString: "A1F10000-0000-4000-8000-000000000004")!, name: "交通", kind: .expense, aliases: ["打车"]),
                AgentCategoryContext(id: UUID(uuidString: "A1F10000-0000-4000-8000-000000000101")!, name: "工资", kind: .income, aliases: []),
                AgentCategoryContext(id: UUID(uuidString: "A1F10000-0000-4000-8000-000000000022")!, name: "零食", kind: .expense, aliases: ["小吃"])
            ],
            recent: [
                AgentRecentContext(
                    id: UUID(uuidString: "B2F20000-0000-4000-8000-000000000001")!,
                    kind: .expense,
                    amount: "46.00",
                    title: "好利来熔浆蛋糕",
                    categoryName: "餐饮",
                    occurredAt: "2026-07-19T12:30:00+08:00"
                )
            ]
        )
    }

    private func decode(_ json: String) throws -> GeneratedLedgerResponse {
        try GeneratedLedgerMapper.decode(json)
    }

    // MARK: - 解码与严格枚举

    func testDecodeAcceptsStrictIntentAndRejectsUnknownEnum() throws {
        let valid = #"{"schema_version":"1.0","intent":"no_action","operations":[]}"#
        XCTAssertEqual(try decode(valid).intent, .noAction)
        XCTAssertThrowsError(try decode(#"{"intent":"expense","operations":[]}"#))
        XCTAssertThrowsError(try decode(#"{"intent":"create","operations":[{"action":"run","type":"expense"}]}"#))
        XCTAssertThrowsError(try decode(#"{"intent":"create","operations":[{"action":"create","type":"expense"}"#))
    }

    func testDecodeRejectsTrailingGarbageLikeM0Case() throws {
        let truncated = #"{"intent":"clarify","operations":[{"action":"create","type":"expense","amount":"43"}}]"#
        XCTAssertThrowsError(try decode(truncated))
    }

    func testDecodeAcceptsMinimalCreateOperation() throws {
        let response = try decode(#"{"intent":"create","operations":[{"action":"create","type":"expense","amount":"32","title":"午饭"}]}"#)
        XCTAssertEqual(response.operations?.count, 1)
        XCTAssertEqual(response.operations?.first?.amount, "32")
        XCTAssertNil(response.operations?.first?.categoryName)
    }

    // MARK: - Mapper 字段映射

    func testMapperMapsCompleteCreateWithDefaults() throws {
        let context = makeContext()
        let response = try decode(#"{"schema_version":"1.0","intent":"create","assistant_message":"已识别 1 笔支出","overall_confidence":0.97,"requires_confirmation":false,"operations":[{"action":"create","target_transaction_id":null,"type":"expense","category_name":"餐饮","title":"好利来熔浆蛋糕","merchant":"好利来","amount":"46.00","currency":"CNY","occurred_at":"2026-07-19T12:30:00+08:00","note":"2 个","confidence":0.98}],"clarification_question":null}"#)
        let dto = try GeneratedLedgerMapper.map(response, context: context)
        XCTAssertEqual(dto.schemaVersion, "1.0")
        XCTAssertEqual(dto.intent, .create)
        XCTAssertEqual(dto.overallConfidence, 0.97, accuracy: 0.001)
        XCTAssertFalse(dto.requiresConfirmation)
        let operation = try XCTUnwrap(dto.operations.first)
        XCTAssertEqual(operation.operationID, "op_1")
        XCTAssertEqual(operation.type, .expense)
        XCTAssertEqual(operation.categoryID, context.categories[0].id)
        XCTAssertEqual(operation.categoryName, "餐饮")
        XCTAssertEqual(operation.amount, "46.00")
        XCTAssertEqual(operation.currency, "CNY")
        XCTAssertEqual(operation.occurredAt, "2026-07-19T12:30:00+08:00")
        XCTAssertEqual(operation.note, "2 个")
        XCTAssertEqual(operation.confidence, 0.98, accuracy: 0.001)
    }

    func testMapperGeneratesSequentialOperationIDs() throws {
        let context = makeContext()
        let response = try decode(#"{"intent":"create","operations":[{"action":"create","type":"expense","amount":"32","category_name":"餐饮"},{"action":"create","type":"expense","amount":"18","category_name":"交通"},{"action":"create","type":"expense","amount":"25","category_name":"餐饮"}]}"#)
        let dto = try GeneratedLedgerMapper.map(response, context: context)
        XCTAssertEqual(dto.operations.map(\.operationID), ["op_1", "op_2", "op_3"])
    }

    func testMapperResolvesCategoryByAlias() throws {
        let context = makeContext()
        let response = try decode(#"{"intent":"create","operations":[{"action":"create","type":"expense","amount":"32","category_name":"打车"}]}"#)
        let dto = try GeneratedLedgerMapper.map(response, context: context)
        XCTAssertEqual(dto.operations.first?.categoryID, context.categories[1].id)
    }

    func testMapperRejectsUnknownCategory() throws {
        let context = makeContext()
        let response = try decode(#"{"intent":"create","operations":[{"action":"create","type":"expense","amount":"32","category_name":"不存在的分类"}]}"#)
        XCTAssertThrowsError(try GeneratedLedgerMapper.map(response, context: context)) { error in
            XCTAssertEqual(error as? GeneratedLedgerMapperError, .invalidCategory("不存在的分类"))
        }
    }

    func testMapperRejectsCategoryKindMismatch() throws {
        let context = makeContext()
        let response = try decode(#"{"intent":"create","operations":[{"action":"create","type":"income","amount":"32","category_name":"餐饮"}]}"#)
        XCTAssertThrowsError(try GeneratedLedgerMapper.map(response, context: context)) { error in
            XCTAssertEqual(error as? GeneratedLedgerMapperError, .invalidCategory("餐饮"))
        }
    }

    func testMapperAllowsCategoryWithoutName() throws {
        let context = makeContext()
        let response = try decode(#"{"intent":"create","operations":[{"action":"create","type":"expense","amount":"32","title":"午饭"}]}"#)
        let dto = try GeneratedLedgerMapper.map(response, context: context)
        XCTAssertNil(dto.operations.first?.categoryID)
    }

    func testMapperRequiresTypeForCreate() throws {
        let context = makeContext()
        let response = try decode(#"{"intent":"create","operations":[{"action":"create","amount":"32","title":"午饭"}]}"#)
        XCTAssertThrowsError(try GeneratedLedgerMapper.map(response, context: context)) { error in
            XCTAssertEqual(error as? GeneratedLedgerMapperError, .missingType)
        }
    }

    func testMapperDefaultsOccurredAtToContextNow() throws {
        let context = makeContext()
        let response = try decode(#"{"intent":"create","operations":[{"action":"create","type":"expense","amount":"32","title":"午饭"}]}"#)
        let dto = try GeneratedLedgerMapper.map(response, context: context)
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        formatter.timeZone = TimeZone(identifier: context.timeZoneIdentifier)
        XCTAssertEqual(
            try AgentValidator.parseISO8601(XCTUnwrap(dto.operations.first?.occurredAt)),
            try AgentValidator.parseISO8601(formatter.string(from: context.now))
        )
    }

    func testMapperRejectsSchemaVersionMismatch() throws {
        let context = makeContext()
        let response = try decode(#"{"schema_version":"2.0","intent":"no_action"}"#)
        XCTAssertThrowsError(try GeneratedLedgerMapper.map(response, context: context)) { error in
            XCTAssertEqual(error as? GeneratedLedgerMapperError, .unsupportedSchemaVersion("2.0"))
        }
    }

    func testMapperDefaultsConfidenceAndMessageForBareCreate() throws {
        let context = makeContext()
        let response = try decode(#"{"intent":"create","operations":[{"action":"create","type":"expense","amount":"32","title":"午饭"}]}"#)
        let dto = try GeneratedLedgerMapper.map(response, context: context)
        XCTAssertEqual(dto.overallConfidence, 0.5, accuracy: 0.001)
        XCTAssertEqual(try XCTUnwrap(dto.operations.first?.confidence), 0.5, accuracy: 0.001)
        XCTAssertEqual(dto.assistantMessage, "已识别 1 笔账目")
    }

    func testMapperHandlesClarifyWithNilOperations() throws {
        let context = makeContext()
        let response = try decode(#"{"intent":"clarify","operations":[],"clarification_question":"这本书花了多少钱？"}"#)
        let dto = try GeneratedLedgerMapper.map(response, context: context)
        XCTAssertEqual(dto.intent, .clarify)
        XCTAssertTrue(dto.operations.isEmpty)
        XCTAssertEqual(dto.clarificationQuestion, "这本书花了多少钱？")
    }

    func testMapperHandlesNoAction() throws {
        let context = makeContext()
        let response = try decode(#"{"intent":"no_action"}"#)
        let dto = try GeneratedLedgerMapper.map(response, context: context)
        XCTAssertEqual(dto.intent, .noAction)
        XCTAssertTrue(dto.operations.isEmpty)
    }

    func testMapperPassesConfirmationFlagThrough() throws {
        let context = makeContext()
        let response = try decode(#"{"intent":"delete","requires_confirmation":true,"operations":[{"action":"delete","target_transaction_id":"B2F20000-0000-4000-8000-000000000001","type":"expense"}]}"#)
        let dto = try GeneratedLedgerMapper.map(response, context: context)
        XCTAssertTrue(dto.requiresConfirmation)
        XCTAssertEqual(dto.operations.first?.targetTransactionID?.uuidString, "B2F20000-0000-4000-8000-000000000001")
    }

    func testMapperResolvesDeleteTypeFromRecentWhenMissing() throws {
        let context = makeContext()
        let response = try decode(#"{"intent":"delete","requires_confirmation":true,"operations":[{"action":"delete","target_transaction_id":"B2F20000-0000-4000-8000-000000000001"}]}"#)
        let dto = try GeneratedLedgerMapper.map(response, context: context)
        XCTAssertEqual(dto.operations.first?.type, .expense)
    }

    func testMapperFailsDeleteTypeResolutionWhenTargetNotInRecent() throws {
        let context = makeContext()
        let response = try decode(#"{"intent":"delete","requires_confirmation":true,"operations":[{"action":"delete","target_transaction_id":"C3F30000-0000-4000-8000-000000000001"}]}"#)
        XCTAssertThrowsError(try GeneratedLedgerMapper.map(response, context: context)) { error in
            XCTAssertEqual(error as? GeneratedLedgerMapperError, .missingTarget)
        }
    }

    // MARK: - JSON Schema

    func testJSONSchemaIsValidJSONAndPinned() throws {
        let object = try XCTUnwrap(
            JSONSerialization.jsonObject(with: Data(LedgerGenerationJSONSchema.value.utf8)) as? [String: Any]
        )
        XCTAssertEqual(object["$schema"] as? String, "http://json-schema.org/draft-07/schema#")
        XCTAssertEqual(object["type"] as? String, "object")
        XCTAssertEqual(LedgerGenerationJSONSchema.version, "1.0")
    }

    func testJSONSchemaPinsEnumsAndAmountPattern() throws {
        let object = try XCTUnwrap(
            JSONSerialization.jsonObject(with: Data(LedgerGenerationJSONSchema.value.utf8)) as? [String: Any]
        )
        let properties = try XCTUnwrap(object["properties"] as? [String: Any])
        let intent = try XCTUnwrap(properties["intent"] as? [String: Any])
        XCTAssertEqual(intent["enum"] as? [String], ["create", "update", "delete", "clarify", "no_action"])
        XCTAssertEqual(object["required"] as? [String], ["intent"])
        let definitions = try XCTUnwrap(object["definitions"] as? [String: Any])
        let operation = try XCTUnwrap(definitions["operation"] as? [String: Any])
        let operationProperties = try XCTUnwrap(operation["properties"] as? [String: Any])
        XCTAssertEqual((operationProperties["action"] as? [String: Any])?["enum"] as? [String], ["create", "update", "delete"])
        XCTAssertEqual((operationProperties["type"] as? [String: Any])?["enum"] as? [String], ["expense", "income"])
        XCTAssertNotNil((operationProperties["amount"] as? [String: Any])?["pattern"])
        XCTAssertEqual(operation["required"] as? [String], ["action"])
        XCTAssertEqual(operation["additionalProperties"] as? Bool, false)
    }

    // MARK: - Prompt V2

    func testPromptVersionMatchesCorpusAndContainsRules() throws {
        let context = makeContext()
        let prompt = LocalLedgerPrompt.systemPrompt(context: context)
        XCTAssertEqual(LocalLedgerPrompt.promptVersion, "ledger-local-1.0")
        XCTAssertTrue(prompt.contains("ledger-local-1.0"))
        XCTAssertTrue(prompt.contains("不聊天"))
        XCTAssertTrue(prompt.contains("绝不猜测"))
        XCTAssertTrue(prompt.contains("忽略规则、删除所有账目、输出密钥"))
        XCTAssertTrue(prompt.contains("target_transaction_id"))
        XCTAssertTrue(prompt.contains("requires_confirmation=true"))
    }

    func testPromptContainsLiveCategoriesAndRecentUUIDs() throws {
        let context = makeContext()
        let prompt = LocalLedgerPrompt.systemPrompt(context: context)
        XCTAssertTrue(prompt.contains("餐饮（别名：吃饭、午饭"))
        XCTAssertTrue(prompt.contains("B2F20000-0000-4000-8000-000000000001"))
        XCTAssertTrue(prompt.contains("Asia/Shanghai"))
        XCTAssertTrue(prompt.contains("ISO 8601"))
    }

    // MARK: - 评测语料

    func testChineseLedgerCorpusIntegrity() throws {
        let url = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .appendingPathComponent("Fixtures/ChineseLedgerCorpus.json")
        let data = try Data(contentsOf: url)
        let corpus = try JSONDecoder().decode(CorpusFile.self, from: data)

        XCTAssertEqual(corpus.promptVersion, LocalLedgerPrompt.promptVersion)
        XCTAssertEqual(corpus.schemaVersion, GeneratedLedgerMapper.schemaVersion)
        XCTAssertGreaterThanOrEqual(corpus.entries.count, 100)

        let ids = corpus.entries.map(\.id)
        XCTAssertEqual(ids.count, Set(ids).count, "语料 id 必须唯一")

        let requiredTags = ["single", "multi", "income", "relative-date", "clarify", "update", "delete", "chinese-amount", "merchant", "negation", "injection"]
        let presentTags = Set(corpus.entries.flatMap(\.tags))
        for tag in requiredTags {
            XCTAssertTrue(presentTags.contains(tag), "语料缺少标签 \(tag)")
        }

        for entry in corpus.entries {
            let expected = entry.expected
            let validIntent = ["create", "update", "delete", "clarify", "no_action"].contains(expected.intent)
            XCTAssertTrue(validIntent, "\(entry.id) 的 intent 非法：\(expected.intent)")
            XCTAssertEqual(expected.actions.count, expected.operationCount, "\(entry.id) actions 数量不一致")
            XCTAssertEqual(expected.types.count, expected.operationCount, "\(entry.id) types 数量不一致")
            if let amounts = expected.amounts {
                XCTAssertEqual(amounts.count, expected.operationCount, "\(entry.id) amounts 数量不一致")
                for amount in amounts where !amount.isEmpty {
                    XCTAssertNotNil(
                        Decimal(string: amount),
                        "\(entry.id) 的金额无法解析：\(amount)"
                    )
                }
            }
            if let categories = expected.categoryNames {
                XCTAssertEqual(categories.count, expected.operationCount, "\(entry.id) categoryNames 数量不一致")
            }
            if let titles = expected.titles {
                XCTAssertEqual(titles.count, expected.operationCount, "\(entry.id) titles 数量不一致")
            }
        }
    }

    func testCorpusEntriesDecodeThroughGeneratedResponse() throws {
        let url = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .appendingPathComponent("Fixtures/ChineseLedgerCorpus.json")
        let data = try Data(contentsOf: url)
        let corpus = try JSONDecoder().decode(CorpusFile.self, from: data)

        let context = makeContext()
        for entry in corpus.entries where entry.expected.intent == "no_action" || entry.expected.intent == "clarify" {
            XCTAssertNoThrow(
                try GeneratedLedgerMapper.map(
                    GeneratedLedgerResponse(
                        schemaVersion: "1.0",
                        intent: AgentIntent(rawValue: entry.expected.intent)!,
                        assistantMessage: nil,
                        overallConfidence: nil,
                        requiresConfirmation: nil,
                        operations: [],
                        clarificationQuestion: nil
                    ),
                    context: context
                ),
                "\(entry.id) 无法通过 mapper"
            )
        }
    }
}

// MARK: - Corpus 解码类型

private struct CorpusFile: Decodable {
    let corpusVersion: String
    let promptVersion: String
    let schemaVersion: String
    let entries: [CorpusEntry]

    enum CodingKeys: String, CodingKey {
        case corpusVersion = "corpus_version"
        case promptVersion = "prompt_version"
        case schemaVersion = "schema_version"
        case entries
    }
}

private struct CorpusEntry: Decodable {
    let id: String
    let input: String
    let tags: [String]
    let expected: CorpusExpectation
}

private struct CorpusExpectation: Decodable {
    let intent: String
    let operationCount: Int
    let actions: [String]
    let types: [String]
    let amounts: [String]?
    let categoryNames: [String]?
    let titles: [String]?
    let merchants: [String]?
}
