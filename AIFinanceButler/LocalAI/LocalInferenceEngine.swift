import Foundation
#if DEBUG
import OSLog

enum LocalAIPerformanceLog {
    static let enabled = ProcessInfo.processInfo.arguments.contains("-localAIPerformance")
    static let logger = Logger(subsystem: "com.example.aifinancebutler.dev", category: "LocalAIPerformance")

    static func milliseconds(since start: ContinuousClock.Instant) -> Double {
        let duration = start.duration(to: .now).components
        return Double(duration.seconds) * 1_000 + Double(duration.attoseconds) / 1e15
    }
}
#endif

/// 一次本地生成的执行结果，供 trace 与 ProviderExecutionTrace 使用。
struct LocalGenerationResult: Sendable, Equatable {
    let output: String
    let inputTokenCount: Int?
    let outputTokenCount: Int?
    let latencyMilliseconds: Int
    let timeToFirstTokenMilliseconds: Int?
    let tokensPerSecond: Double?
}

enum LocalInferenceError: LocalizedError, Equatable {
    case notLoaded
    case modelDirectoryMissing(String)
    case generationFailed(String)

    var errorDescription: String? {
        switch self {
        case .notLoaded: "本地模型尚未加载"
        case .modelDirectoryMissing(let path): "本地模型目录不存在：\(path)"
        case .generationFailed(let message): "本地模型生成失败：\(message)"
        }
    }
}

/// 本地推理引擎边界。engine 不接触 Repository / ModelContext / UI。
/// 当前实现：MLXDirectEngine（iOS 26）；iOS 27 的 MLXFoundationEngine 在依赖支持后接入。
protocol LocalInferenceEngine: Sendable {
    var executionPath: ExecutionPath { get }

    /// 从已校验的安装目录加载模型；重复 load 同一目录应幂等。
    func load(modelDirectory: URL) async throws

    /// 串行生成一段文本，支持 Task cancellation。
    func generate(systemPrompt: String, userInput: String) async throws -> LocalGenerationResult

    /// 释放模型与显存；取消未完成生成。
    func unload() async
}

enum LocalInferenceEngineFactory {
    static func make() -> any LocalInferenceEngine {
        #if canImport(MLXFoundationModels)
        if #available(iOS 27.0, *) {
            return MLXFoundationEngine()
        }
        #endif
        return MLXDirectEngine()
    }
}
