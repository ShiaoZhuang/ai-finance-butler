import Foundation

enum ExecutionPath: String, Codable, Sendable, Equatable {
    case mlxFoundationModels
    case mlxDirect
    case appleSystemFoundationModels
    case deepSeekHTTP
    case mock
}

struct ProviderExecutionTrace: Sendable, Equatable {
    let providerID: String
    let modelID: String
    let modelRevision: String?
    let executionPath: ExecutionPath
    let rawOutput: String?
    let inputTokenCount: Int?
    let outputTokenCount: Int?
    let cachedInputTokenCount: Int?
    let latencyMilliseconds: Int
    let timeToFirstTokenMilliseconds: Int?
    let tokensPerSecond: Double?

    init(
        providerID: String,
        modelID: String,
        modelRevision: String? = nil,
        executionPath: ExecutionPath,
        rawOutput: String? = nil,
        inputTokenCount: Int? = nil,
        outputTokenCount: Int? = nil,
        cachedInputTokenCount: Int? = nil,
        latencyMilliseconds: Int,
        timeToFirstTokenMilliseconds: Int? = nil,
        tokensPerSecond: Double? = nil
    ) {
        self.providerID = providerID
        self.modelID = modelID
        self.modelRevision = modelRevision
        self.executionPath = executionPath
        self.rawOutput = rawOutput
        self.inputTokenCount = inputTokenCount
        self.outputTokenCount = outputTokenCount
        self.cachedInputTokenCount = cachedInputTokenCount
        self.latencyMilliseconds = latencyMilliseconds
        self.timeToFirstTokenMilliseconds = timeToFirstTokenMilliseconds
        self.tokensPerSecond = tokensPerSecond
    }
}

struct ProviderExecutionResult: Sendable, Equatable {
    let response: AgentResponseDTO
    let trace: ProviderExecutionTrace
}
