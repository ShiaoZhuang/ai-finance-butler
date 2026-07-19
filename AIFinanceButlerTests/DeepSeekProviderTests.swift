import XCTest
@testable import AIFinanceButler

@MainActor
final class DeepSeekProviderTests: XCTestCase {
    func testHTTPPathPreservesV1RequestAndDecodesExecutionEnvelope() async throws {
        let content = #"{"schema_version":"1.0","intent":"no_action","assistant_message":"无操作","overall_confidence":1,"requires_confirmation":false,"operations":[],"clarification_question":null}"#
        let responseData = try JSONSerialization.data(withJSONObject: [
            "choices": [["message": ["content": content]]],
            "usage": [
                "prompt_tokens": 120,
                "completion_tokens": 20,
                "prompt_tokens_details": ["cached_tokens": 12]
            ]
        ])
        let session = makeSession { request in
            XCTAssertEqual(request.url?.absoluteString, "https://api.deepseek.com/chat/completions")
            XCTAssertEqual(request.httpMethod, "POST")
            XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer test-key")
            let bodyData = try requestBodyData(request)
            let body = try XCTUnwrap(JSONSerialization.jsonObject(with: bodyData) as? [String: Any])
            XCTAssertEqual(body["model"] as? String, "deepseek-v4-flash")
            XCTAssertEqual((body["response_format"] as? [String: Any])?["type"] as? String, "json_object")
            XCTAssertEqual((body["thinking"] as? [String: Any])?["type"] as? String, "disabled")
            XCTAssertEqual(body["max_tokens"] as? Int, 1_800)
            return (200, responseData)
        }
        defer { StubURLProtocol.handler = nil }
        let provider = DeepSeekProvider(
            configuration: DeepSeekConfiguration(
                baseURL: URL(string: "https://api.deepseek.com")!,
                model: "deepseek-v4-flash",
                apiKey: "test-key",
                maxRetries: 0
            ),
            session: session
        )
        let ledger = try TestLedger()
        let context = try AgentContextBuilder(repository: ledger.repository).build()

        let result = try await provider.interpret(text: "不记账", context: context, requestID: UUID())

        XCTAssertEqual(result.response.intent, .noAction)
        XCTAssertEqual(result.trace.providerID, "deepseek")
        XCTAssertEqual(result.trace.modelID, "deepseek-v4-flash")
        XCTAssertEqual(result.trace.executionPath, .deepSeekHTTP)
        XCTAssertEqual(result.trace.inputTokenCount, 120)
        XCTAssertEqual(result.trace.outputTokenCount, 20)
        XCTAssertEqual(result.trace.cachedInputTokenCount, 12)
        XCTAssertNotNil(result.trace.rawOutput)
    }

    func testHTTPFailureCarriesTraceAndRawOutput() async throws {
        let responseData = Data(#"{"error":{"message":"busy"}}"#.utf8)
        let session = makeSession { _ in (503, responseData) }
        defer { StubURLProtocol.handler = nil }
        let provider = DeepSeekProvider(
            configuration: DeepSeekConfiguration(
                baseURL: URL(string: "https://api.deepseek.com")!,
                model: "deepseek-v4-flash",
                apiKey: "test-key",
                maxRetries: 0
            ),
            session: session
        )
        let ledger = try TestLedger()
        let context = try AgentContextBuilder(repository: ledger.repository).build()

        do {
            _ = try await provider.interpret(text: "午饭32", context: context, requestID: UUID())
            XCTFail("503 必须失败")
        } catch let error as AIProviderError {
            XCTAssertEqual(error.errorDescription, "AI 服务暂时不可用（503）")
            XCTAssertEqual(error.executionTrace?.providerID, "deepseek")
            XCTAssertEqual(error.executionTrace?.executionPath, .deepSeekHTTP)
            XCTAssertTrue(try XCTUnwrap(error.rawAPIResponse).contains("busy"))
        }
    }

    func testLedgerAgentDeepSeekSelectionPreservesNoActionAndDebugOutput() async throws {
        let content = #"{"schema_version":"1.0","intent":"no_action","assistant_message":"没有可执行操作","overall_confidence":1,"requires_confirmation":false,"operations":[],"clarification_question":null}"#
        let responseData = try JSONSerialization.data(withJSONObject: [
            "choices": [["message": ["content": content]]]
        ])
        let session = makeSession { _ in (200, responseData) }
        defer { StubURLProtocol.handler = nil }
        let provider = DeepSeekProvider(
            configuration: DeepSeekConfiguration(
                baseURL: URL(string: "https://api.deepseek.com")!,
                model: "deepseek-v4-flash",
                apiKey: "test-key",
                maxRetries: 0
            ),
            session: session
        )
        let ledger = try TestLedger(
            providerMode: .deepSeek,
            registrations: [.init(selection: .deepSeek) { provider }]
        )
        ledger.settings.retainOriginalInput = true
        let requestID = UUID()

        let outcome = try await ledger.agent.submit("这不是一笔账", requestID: requestID)

        guard case .noAction(let message) = outcome else { return XCTFail("应保持 V1 no_action 行为") }
        XCTAssertEqual(message, "没有可执行操作")
        let debug = try XCTUnwrap(ledger.repository.conversationDebugPayload(id: requestID))
        XCTAssertTrue(try XCTUnwrap(debug.rawAPIResponse).contains("choices"))
    }

    private func makeSession(
        handler: @escaping (URLRequest) throws -> (Int, Data)
    ) -> URLSession {
        StubURLProtocol.handler = handler
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [StubURLProtocol.self]
        return URLSession(configuration: configuration)
    }
}

private func requestBodyData(_ request: URLRequest) throws -> Data {
    if let body = request.httpBody { return body }
    let stream = try XCTUnwrap(request.httpBodyStream)
    stream.open()
    defer { stream.close() }
    var data = Data()
    var buffer = [UInt8](repeating: 0, count: 4_096)
    while true {
        let count = stream.read(&buffer, maxLength: buffer.count)
        if count < 0 { throw stream.streamError ?? URLError(.cannotDecodeContentData) }
        if count == 0 { return data }
        data.append(buffer, count: count)
    }
}

private final class StubURLProtocol: URLProtocol {
    static var handler: ((URLRequest) throws -> (Int, Data))?

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        do {
            let handler = try XCTUnwrap(Self.handler)
            let (statusCode, data) = try handler(request)
            let response = HTTPURLResponse(
                url: try XCTUnwrap(request.url),
                statusCode: statusCode,
                httpVersion: "HTTP/1.1",
                headerFields: ["Content-Type": "application/json"]
            )!
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: data)
            client?.urlProtocolDidFinishLoading(self)
        } catch {
            client?.urlProtocol(self, didFailWithError: error)
        }
    }

    override func stopLoading() {}
}
