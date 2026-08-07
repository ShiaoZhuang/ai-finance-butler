import Foundation

/// iOS 27 首选路径：`MLXLanguageModel + LanguageModelSession + @Generable`。
///
/// 阻塞状态：稳定版 `mlx-swift-lm 3.31.4` 未导出 `MLXFoundationModels`（含 `MLXLanguageModel`），
/// 且项目禁止使用浮动 `main`。`@Generable` 类型的字段语义已在 M3 的 compile probe 验证；
/// 本引擎在依赖 release 导出桥接后启用，逻辑与 `MLXDirectEngine` 共用
/// `LocalLedgerPrompt` / `GeneratedLedgerMapper` / `AgentValidator`。
#if canImport(MLXFoundationModels)
import FoundationModels
import MLXFoundationModels
import MLXLMCommon

@available(iOS 27.0, *)
actor MLXFoundationEngine: LocalInferenceEngine {
    let executionPath: ExecutionPath = .mlxFoundationModels

    private var session: LanguageModelSession?

    func load(modelDirectory: URL) async throws {
        throw LocalInferenceError.generationFailed("MLXFoundationModels 桥接尚未在稳定依赖中导出")
    }

    func generate(systemPrompt: String, userInput: String) async throws -> LocalGenerationResult {
        throw LocalInferenceError.generationFailed("MLXFoundationModels 桥接尚未在稳定依赖中导出")
    }

    func unload() async {
        session = nil
    }
}
#endif
