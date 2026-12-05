import Foundation
import MLXLLM
import MLXLMCommon
import Tokenizers
#if DEBUG
import OSLog
#endif

/// iOS 26 兼容路径：直接使用 mlx-swift-lm 的 `LLMModelFactory` 从本地目录加载并生成。
/// 不使用 `#huggingFaceTokenizerLoader()` 宏（避免 CLI 构建的 macro 校验要求），
/// 手工实现同语义的 TokenizerLoader 桥接。
actor MLXDirectEngine: LocalInferenceEngine {
    nonisolated let executionPath: ExecutionPath = .mlxDirect

    private var container: ModelContainer?

    func load(modelDirectory: URL) async throws {
        guard FileManager.default.fileExists(atPath: modelDirectory.path) else {
            throw LocalInferenceError.modelDirectoryMissing(modelDirectory.path)
        }
#if DEBUG
        let loadStarted = ContinuousClock.now
#endif
        let container = try await LLMModelFactory.shared.loadContainer(
            from: modelDirectory,
            using: TransformersTokenizerLoader()
        )
        self.container = container
#if DEBUG
        if LocalAIPerformanceLog.enabled {
            let loadMS = LocalAIPerformanceLog.milliseconds(since: loadStarted)
            LocalAIPerformanceLog.logger.notice("model_loaded load_ms=\(loadMS, privacy: .public)")
        }
#endif
    }

    func generate(systemPrompt: String, userInput: String) async throws -> LocalGenerationResult {
        guard let container else { throw LocalInferenceError.notLoaded }
        let startedAt = ContinuousClock.now
#if DEBUG
        let thermalStart = ProcessInfo.processInfo.thermalState.rawValue
#endif
        let input = UserInput(
            chat: [
                .system(systemPrompt),
                .user(userInput),
            ],
            additionalContext: ["enable_thinking": false]
        )
        let prepared = try await container.prepare(input: input)
#if DEBUG
        let inputPreparationMS = LocalAIPerformanceLog.milliseconds(since: startedAt)
#endif
        let parameters = GenerateParameters(
            maxTokens: LocalLedgerPrompt.maxOutputTokens,
            temperature: 0,
            topP: 1,
            topK: 0,
            minP: 0,
            prefillStepSize: 512
        )
        let stream = try await container.generate(input: prepared, parameters: parameters)
        var output = ""
        var timeToFirstTokenMilliseconds: Int?
        var completionInfo: GenerateCompletionInfo?
        for await generation in stream {
            try Task.checkCancellation()
            switch generation {
            case .chunk(let chunk):
                if timeToFirstTokenMilliseconds == nil, !chunk.isEmpty {
                    timeToFirstTokenMilliseconds = elapsedMilliseconds(since: startedAt)
                }
                output += chunk
            case .info(let info):
                completionInfo = info
            case .toolCall:
                break
            }
        }
        let result = LocalGenerationResult(
            output: output,
            inputTokenCount: completionInfo?.promptTokenCount,
            outputTokenCount: completionInfo?.generationTokenCount,
            latencyMilliseconds: elapsedMilliseconds(since: startedAt),
            timeToFirstTokenMilliseconds: timeToFirstTokenMilliseconds,
            tokensPerSecond: completionInfo?.tokensPerSecond
        )
#if DEBUG
        if LocalAIPerformanceLog.enabled, let info = completionInfo {
            let thermalEnd = ProcessInfo.processInfo.thermalState.rawValue
            let stopReason = String(describing: info.stopReason)
            LocalAIPerformanceLog.logger.notice("""
                generation input_tokens=\(info.promptTokenCount, privacy: .public) output_tokens=\(info.generationTokenCount, privacy: .public) \
                input_prepare_ms=\(inputPreparationMS, privacy: .public) prefill_ms=\(info.promptTime * 1_000, privacy: .public) \
                prefill_tps=\(info.promptTokensPerSecond, privacy: .public) first_text_ms=\(result.timeToFirstTokenMilliseconds ?? -1, privacy: .public) \
                decode_ms=\(info.generateTime * 1_000, privacy: .public) decode_tps=\(info.tokensPerSecond, privacy: .public) \
                generation_ms=\(result.latencyMilliseconds, privacy: .public) thermal_start=\(thermalStart, privacy: .public) \
                thermal_end=\(thermalEnd, privacy: .public) stop=\(stopReason, privacy: .public)
                """)
        }
#endif
        return result
    }

    func unload() async {
#if DEBUG
        if LocalAIPerformanceLog.enabled, container != nil {
            LocalAIPerformanceLog.logger.notice("model_unloaded")
        }
#endif
        container = nil
    }
}

/// 与 `#huggingFaceTokenizerLoader()` 展开等价的 TokenizerLoader：
/// 从本地目录用 `Tokenizers.AutoTokenizer` 加载并桥接为 MLXLMCommon.Tokenizer。
private struct TransformersTokenizerLoader: TokenizerLoader {
    func load(from directory: URL) async throws -> any MLXLMCommon.Tokenizer {
        let upstream = try await AutoTokenizer.from(modelFolder: directory)
        return TokenizerBridge(upstream)
    }
}

private struct TokenizerBridge: MLXLMCommon.Tokenizer {
    private let upstream: any Tokenizers.Tokenizer

    init(_ upstream: any Tokenizers.Tokenizer) {
        self.upstream = upstream
    }

    func encode(text: String, addSpecialTokens: Bool) -> [Int] {
        upstream.encode(text: text, addSpecialTokens: addSpecialTokens)
    }

    func decode(tokenIds: [Int], skipSpecialTokens: Bool) -> String {
        upstream.decode(tokens: tokenIds, skipSpecialTokens: skipSpecialTokens)
    }

    func convertTokenToId(_ token: String) -> Int? {
        upstream.convertTokenToId(token)
    }

    func convertIdToToken(_ id: Int) -> String? {
        upstream.convertIdToToken(id)
    }

    var bosToken: String? { upstream.bosToken }
    var eosToken: String? { upstream.eosToken }
    var unknownToken: String? { upstream.unknownToken }

    func applyChatTemplate(
        messages: [[String: any Sendable]],
        tools: [[String: any Sendable]]?,
        additionalContext: [String: any Sendable]?
    ) throws -> [Int] {
        do {
            return try upstream.applyChatTemplate(
                messages: messages,
                tools: tools,
                additionalContext: additionalContext
            )
        } catch Tokenizers.TokenizerError.missingChatTemplate {
            throw MLXLMCommon.TokenizerError.missingChatTemplate
        }
    }
}

private func elapsedMilliseconds(since start: ContinuousClock.Instant) -> Int {
    let duration = start.duration(to: .now)
    return Int((Double(duration.components.seconds) * 1_000)
        + (Double(duration.components.attoseconds) / 1_000_000_000_000_000))
}
