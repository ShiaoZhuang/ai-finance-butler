import XCTest
@testable import AIFinanceButler

@MainActor
final class PromptAndDecoderTests: XCTestCase {
    func testCustomCategoryAppearsImmediatelyAndDisabledOneDisappears() throws {
        let ledger = try TestLedger()
        let custom = LedgerCategory(kind: .expense, name: "咖啡豆", symbolName: "cup.and.heat.waves.fill", colorHex: "A07654", aliases: ["手冲"])
        try ledger.repository.save(custom)
        var context = try AgentContextBuilder(repository: ledger.repository).build()
        XCTAssertTrue(PromptBuilder.systemPrompt(context: context).contains(custom.id.uuidString))
        custom.isEnabled = false
        try ledger.repository.save(custom)
        context = try AgentContextBuilder(repository: ledger.repository).build()
        XCTAssertFalse(PromptBuilder.systemPrompt(context: context).contains(custom.id.uuidString))
    }

    func testDecoderAcceptsJSONAndCodeFenceButRejectsGarbage() throws {
        let json = #"{"schema_version":"1.0","intent":"no_action","assistant_message":"无操作","overall_confidence":1,"requires_confirmation":false,"operations":[],"clarification_question":null}"#
        XCTAssertEqual(try DeepSeekProvider.decodeContent(json).intent, .noAction)
        XCTAssertEqual(try DeepSeekProvider.decodeContent("```json\n\(json)\n```").intent, .noAction)
        XCTAssertThrowsError(try DeepSeekProvider.decodeContent("not-json")) { error in
            XCTAssertEqual((error as? AIProviderError)?.rawAPIResponse, "not-json")
        }
    }
}
