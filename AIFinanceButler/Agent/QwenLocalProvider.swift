import Foundation

/// 本地 Qwen provider：LocalLedgerPrompt → LocalRuntimeCoordinator → GeneratedLedgerMapper。
/// 与 DeepSeek/Mock 一样不接触 Repository / ModelContext；所有写入仍由 AgentValidator 把关。
struct QwenLocalProvider: AIProvider {
    let manifest: LocalModelManifest
    let runtime: LocalRuntimeCoordinator

    func interpret(text: String, context: AgentContext, requestID: UUID) async throws -> ProviderExecutionResult {
        let startedAt = Date()
        // 本地输入增强：中文金额转写 + 相对日期展开，降低小模型识别负担（不影响显示与对话记录原文）。
        let normalizedText = LocalInputEnhancer.enhance(
            text,
            now: context.now,
            timeZone: TimeZone(identifier: context.timeZoneIdentifier) ?? .current
        )
        let systemPrompt = LocalLedgerPrompt.systemPrompt(context: context)
        let generation: LocalGenerationResult
        do {
            generation = try await runtime.generate(
                systemPrompt: systemPrompt,
                userInput: normalizedText,
                manifest: manifest
            )
        } catch let error as LocalInferenceError {
            throw AIProviderError.localUnavailable(
                error.localizedDescription,
                trace: makeTrace(startedAt: startedAt)
            )
        } catch {
            if error is CancellationError { throw error }
            throw AIProviderError.localUnavailable(
                error.localizedDescription,
                trace: makeTrace(startedAt: startedAt)
            )
        }

        let trace = makeTrace(startedAt: startedAt, generation: generation)
        let extracted = Self.extractJSON(from: generation.output)
        let generated: GeneratedLedgerResponse
        do {
            generated = try GeneratedLedgerMapper.decode(extracted)
        } catch {
            throw AIProviderError.malformedResponse(
                rawResponse: generation.output,
                trace: trace
            )
        }
        let response: AgentResponseDTO
        do {
            response = try GeneratedLedgerMapper.map(generated, context: context)
        } catch {
            throw AIProviderError.malformedResponse(
                rawResponse: generation.output,
                trace: trace
            )
        }
        return ProviderExecutionResult(response: response, trace: trace)
    }

    /// 提取最外层 JSON 对象；兼容 Markdown fence 与前后杂散文本。
    static func extractJSON(from rawOutput: String) -> String {
        var text = rawOutput.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.hasPrefix("```") {
            text = text.replacingOccurrences(of: "```json", with: "")
                .replacingOccurrences(of: "```JSON", with: "")
                .replacingOccurrences(of: "```", with: "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
        }
        if let first = text.firstIndex(of: "{"), let last = text.lastIndex(of: "}"), first <= last {
            return String(text[first ... last])
        }
        return text
    }

    private func makeTrace(
        startedAt: Date,
        generation: LocalGenerationResult? = nil
    ) -> ProviderExecutionTrace {
        ProviderExecutionTrace(
            providerID: "local-qwen",
            modelID: manifest.upstreamModelID,
            modelRevision: manifest.revisionSHA,
            executionPath: runtime.executionPath,
            rawOutput: generation?.output,
            inputTokenCount: generation?.inputTokenCount,
            outputTokenCount: generation?.outputTokenCount,
            latencyMilliseconds: generation?.latencyMilliseconds ?? max(0, Int(Date().timeIntervalSince(startedAt) * 1_000)),
            timeToFirstTokenMilliseconds: generation?.timeToFirstTokenMilliseconds,
            tokensPerSecond: generation?.tokensPerSecond
        )
    }
}
