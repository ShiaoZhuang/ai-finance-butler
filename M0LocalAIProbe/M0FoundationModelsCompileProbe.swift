#if compiler(>=6.4) && canImport(FoundationModels)
import FoundationModels

/// Compile-only M0 proof that iOS 27 Foundation Models APIs remain isolated from the
/// iOS 26 deployment path. This is not registered as a production provider.
@available(iOS 27.0, *)
@Generable
struct M0FoundationGeneratedOperation {
    @Guide(.anyOf(["create", "update", "delete"]))
    var action: String

    @Guide(.anyOf(["expense", "income"]))
    var type: String

    var amount: String?
    var title: String?
}

@available(iOS 27.0, *)
@Generable
struct M0FoundationGeneratedResponse {
    @Guide(.anyOf(["create", "update", "delete", "clarify", "no_action"]))
    var intent: String

    var requiresConfirmation: Bool
    var operations: [M0FoundationGeneratedOperation]
}

@available(iOS 27.0, *)
enum M0FoundationModelsCompileProbe {
    static func makeSession<Model: LanguageModel>(model: Model) -> LanguageModelSession {
        LanguageModelSession(
            model: model,
            instructions: "只做中文记账信息抽取，不聊天，不猜金额。"
        )
    }

    static func respond<Model: LanguageModel>(
        model: Model,
        prompt: String
    ) async throws -> M0FoundationGeneratedResponse {
        let session = makeSession(model: model)
        let response = try await session.respond(
            to: prompt,
            generating: M0FoundationGeneratedResponse.self
        )
        return response.content
    }
}
#endif
