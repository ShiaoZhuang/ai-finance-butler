#if compiler(>=6.4) && canImport(FoundationModels)
import FoundationModels
import Foundation

/// Compile-only M3 proof: the unified generation schema (GeneratedLedgerResponse) stays
/// expressible with iOS 27 `@Generable` + `@Guide`, field-for-field aligned with the
/// Codable types and the JSON Schema used by the iOS 26 guided path.
/// Not a production provider.
@available(iOS 27.0, *)
@Generable
struct M3FoundationGeneratedOperation {
    @Guide(.anyOf(["create", "update", "delete"]))
    var action: String

    var target_transaction_id: String?

    @Guide(.anyOf(["expense", "income"]))
    var type: String?

    var category_name: String?
    var title: String?
    var merchant: String?
    var amount: String?
    var currency: String?
    var occurred_at: String?
    var note: String?
    var confidence: Double?
}

@available(iOS 27.0, *)
@Generable
struct M3FoundationGeneratedResponse {
    var schema_version: String?

    @Guide(.anyOf(["create", "update", "delete", "clarify", "no_action"]))
    var intent: String

    var assistant_message: String?
    var overall_confidence: Double?
    var requires_confirmation: Bool?
    var operations: [M3FoundationGeneratedOperation]?
    var clarification_question: String?
}

@available(iOS 27.0, *)
enum M3FoundationModelsCompileProbe {
    static func respond<Model: LanguageModel>(
        model: Model,
        prompt: String
    ) async throws -> M3FoundationGeneratedResponse {
        let session = LanguageModelSession(
            model: model,
            instructions: "只做中文记账信息抽取，不聊天，不猜金额。"
        )
        let response = try await session.respond(
            to: prompt,
            generating: M3FoundationGeneratedResponse.self
        )
        return response.content
    }
}
#endif
