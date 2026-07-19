import Foundation

struct DeepSeekConfiguration: Sendable {
    var baseURL: URL
    var model: String
    var apiKey: String
    var timeout: TimeInterval = 30
    var maxRetries = 2
}

struct DeepSeekProvider: AIProvider {
    let configuration: DeepSeekConfiguration
    let session: URLSession

    init(configuration: DeepSeekConfiguration, session: URLSession? = nil) {
        self.configuration = configuration
        if let session {
            self.session = session
        } else {
            let config = URLSessionConfiguration.ephemeral
            config.timeoutIntervalForRequest = configuration.timeout
            config.timeoutIntervalForResource = configuration.timeout + 10
            config.waitsForConnectivity = true
            self.session = URLSession(configuration: config)
        }
    }

    func interpret(text: String, context: AgentContext, requestID: UUID) async throws -> ProviderExecutionResult {
        let startedAt = Date()
        let endpoint = configuration.baseURL
            .appendingPathComponent("chat")
            .appendingPathComponent("completions")
        guard endpoint.scheme == "https", !configuration.model.isEmpty, !configuration.apiKey.isEmpty else {
            throw AIProviderError.invalidConfiguration
        }
        let body = RequestBody(
            model: configuration.model,
            messages: [
                .init(role: "system", content: PromptBuilder.systemPrompt(context: context)),
                .init(role: "user", content: text)
            ],
            responseFormat: .init(type: "json_object"),
            thinking: .init(type: "disabled"),
            maxTokens: 1800,
            temperature: 0.1,
            user: requestID.uuidString
        )
        var request = URLRequest(url: endpoint)
        request.httpMethod = "POST"
        request.timeoutInterval = configuration.timeout
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("Bearer \(configuration.apiKey)", forHTTPHeaderField: "Authorization")
        request.httpBody = try JSONEncoder().encode(body)

        var lastError: Error = AIProviderError.transport("unknown")
        for attempt in 0...configuration.maxRetries {
            do {
                let (data, response) = try await session.data(for: request)
                guard let http = response as? HTTPURLResponse else {
                    let rawResponse = Self.debugString(data)
                    throw AIProviderError.malformedResponse(
                        rawResponse: rawResponse,
                        trace: makeTrace(startedAt: startedAt, rawOutput: rawResponse)
                    )
                }
                let rawResponse = Self.debugString(data)
                guard 200..<300 ~= http.statusCode else {
                    let error = AIProviderError.rejected(
                        http.statusCode,
                        rawResponse: rawResponse,
                        trace: makeTrace(startedAt: startedAt, rawOutput: rawResponse)
                    )
                    if (http.statusCode == 429 || http.statusCode >= 500), attempt < configuration.maxRetries {
                        lastError = error
                        try await backoff(attempt: attempt)
                        continue
                    }
                    throw error
                }
                let envelope: ResponseEnvelope
                do {
                    envelope = try JSONDecoder().decode(ResponseEnvelope.self, from: data)
                } catch {
                    throw AIProviderError.malformedResponse(
                        rawResponse: rawResponse,
                        trace: makeTrace(startedAt: startedAt, rawOutput: rawResponse)
                    )
                }
                guard let content = envelope.choices.first?.message.content,
                      !content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                    throw AIProviderError.emptyContent(
                        rawResponse: rawResponse,
                        trace: makeTrace(startedAt: startedAt, rawOutput: rawResponse, usage: envelope.usage)
                    )
                }
                let decodedResponse: AgentResponseDTO
                do {
                    decodedResponse = try Self.decodeContent(content)
                } catch let error as AIProviderError {
                    throw error.attachingTrace(
                        makeTrace(startedAt: startedAt, rawOutput: rawResponse, usage: envelope.usage)
                    )
                }
                return ProviderExecutionResult(
                    response: decodedResponse,
                    trace: makeTrace(startedAt: startedAt, rawOutput: rawResponse, usage: envelope.usage)
                )
            } catch is CancellationError {
                throw CancellationError()
            } catch let error as AIProviderError {
                let tracedError = error.executionTrace == nil
                    ? error.attachingTrace(makeTrace(startedAt: startedAt, rawOutput: error.rawAPIResponse))
                    : error
                lastError = tracedError
                if attempt < configuration.maxRetries,
                   case .transport = tracedError {
                    try await backoff(attempt: attempt)
                    continue
                }
                throw tracedError
            } catch {
                lastError = AIProviderError.transport(
                    error.localizedDescription,
                    trace: makeTrace(startedAt: startedAt, rawOutput: nil)
                )
                if attempt < configuration.maxRetries {
                    try await backoff(attempt: attempt)
                    continue
                }
            }
        }
        throw lastError
    }

    static func decodeContent(_ content: String) throws -> AgentResponseDTO {
        var text = content.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.hasPrefix("```") {
            text = text.replacingOccurrences(of: "```json", with: "")
                .replacingOccurrences(of: "```JSON", with: "")
                .replacingOccurrences(of: "```", with: "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
        }
        guard let data = text.data(using: .utf8) else {
            throw AIProviderError.malformedResponse(rawResponse: content)
        }
        do { return try JSONDecoder().decode(AgentResponseDTO.self, from: data) }
        catch { throw AIProviderError.malformedResponse(rawResponse: content) }
    }

    static func debugString(_ data: Data) -> String {
        guard !data.isEmpty else { return "（空响应）" }
        if let object = try? JSONSerialization.jsonObject(with: data),
           let pretty = try? JSONSerialization.data(withJSONObject: object, options: [.prettyPrinted, .sortedKeys]),
           let text = String(data: pretty, encoding: .utf8) {
            return text
        }
        return String(data: data, encoding: .utf8) ?? data.base64EncodedString()
    }

    private func makeTrace(
        startedAt: Date,
        rawOutput: String?,
        usage: ResponseEnvelope.Usage? = nil
    ) -> ProviderExecutionTrace {
        let latencyMilliseconds = max(0, Int(Date().timeIntervalSince(startedAt) * 1_000))
        let tokensPerSecond: Double?
        if let outputTokens = usage?.completionTokens, outputTokens > 0, latencyMilliseconds > 0 {
            tokensPerSecond = Double(outputTokens) / (Double(latencyMilliseconds) / 1_000)
        } else {
            tokensPerSecond = nil
        }
        return ProviderExecutionTrace(
            providerID: "deepseek",
            modelID: configuration.model,
            executionPath: .deepSeekHTTP,
            rawOutput: rawOutput,
            inputTokenCount: usage?.promptTokens,
            outputTokenCount: usage?.completionTokens,
            cachedInputTokenCount: usage?.promptTokensDetails?.cachedTokens,
            latencyMilliseconds: latencyMilliseconds,
            tokensPerSecond: tokensPerSecond
        )
    }

    private func backoff(attempt: Int) async throws {
        let seconds = pow(2.0, Double(attempt)) * 0.45 + Double.random(in: 0...0.25)
        try await Task.sleep(for: .seconds(seconds))
    }

    private struct RequestBody: Encodable {
        struct Message: Encodable { let role: String; let content: String }
        struct ResponseFormat: Encodable { let type: String }
        struct Thinking: Encodable { let type: String }
        let model: String
        let messages: [Message]
        let responseFormat: ResponseFormat
        let thinking: Thinking
        let maxTokens: Int
        let temperature: Double
        let user: String

        enum CodingKeys: String, CodingKey {
            case model, messages, thinking, temperature, user
            case responseFormat = "response_format"
            case maxTokens = "max_tokens"
        }
    }

    private struct ResponseEnvelope: Decodable {
        struct Choice: Decodable {
            struct Message: Decodable { let content: String? }
            let message: Message
        }
        let choices: [Choice]
        let usage: Usage?

        struct Usage: Decodable {
            struct PromptTokensDetails: Decodable {
                let cachedTokens: Int?

                enum CodingKeys: String, CodingKey {
                    case cachedTokens = "cached_tokens"
                }
            }

            let promptTokens: Int?
            let completionTokens: Int?
            let promptTokensDetails: PromptTokensDetails?

            enum CodingKeys: String, CodingKey {
                case promptTokens = "prompt_tokens"
                case completionTokens = "completion_tokens"
                case promptTokensDetails = "prompt_tokens_details"
            }
        }
    }
}
