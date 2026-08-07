import XCTest
@testable import AIFinanceButler

@MainActor
final class QwenLocalProviderTests: XCTestCase {
    private func makeContext() -> AgentContext {
        AgentContext(
            now: Date(timeIntervalSince1970: 1_800_000_000),
            timeZoneIdentifier: "Asia/Shanghai",
            localeIdentifier: "zh_CN",
            currencyCode: "CNY",
            categories: [
                AgentCategoryContext(id: UUID(uuidString: "A1F10000-0000-4000-8000-000000000001")!, name: "餐饮", kind: .expense, aliases: ["午饭"]),
                AgentCategoryContext(id: UUID(uuidString: "A1F10000-0000-4000-8000-000000000101")!, name: "工资", kind: .income, aliases: [])
            ],
            recent: []
        )
    }

    private func makeProvider(engine: StubLocalEngine) throws -> QwenLocalProvider {
        let fixture = try StoreFixture()
        let payload = Data("fake-model".utf8)
        let manifest = makeManifest(id: "provider-test-model", payload: payload)
        let staging = try fixture.store.prepareStaging(for: manifest)
        let fileURL = try fixture.store.artifactURL(
            relativePath: manifest.files[0].relativePath,
            in: staging
        )
        try payload.write(to: fileURL)
        try fixture.store.install(manifest, from: staging)
        let runtime = LocalRuntimeCoordinator(engine: engine, store: fixture.store)
        return QwenLocalProvider(manifest: manifest, runtime: runtime)
    }

    func testInterpretMapsGeneratedResponseToDTOAndTrace() async throws {
        let engine = StubLocalEngine(
            output: #"{"schema_version":"1.0","intent":"create","operations":[{"action":"create","type":"expense","amount":"46.00","category_name":"餐饮","title":"熔浆蛋糕","merchant":"好利来","occurred_at":"2026-07-19T12:30:00+08:00"}]}"#,
            inputTokenCount: 120,
            outputTokenCount: 40,
            tokensPerSecond: 55
        )
        let provider = try makeProvider(engine: engine)
        let result = try await provider.interpret(text: "好利来买了两个熔浆蛋糕花了46", context: makeContext(), requestID: UUID())

        XCTAssertEqual(result.response.intent, .create)
        XCTAssertEqual(result.response.operations.first?.amount, "46.00")
        XCTAssertEqual(result.response.operations.first?.categoryName, "餐饮")
        XCTAssertEqual(result.trace.providerID, "local-qwen")
        XCTAssertEqual(result.trace.modelID, "tests/provider-test-model")
        XCTAssertEqual(result.trace.modelRevision, String(repeating: "a", count: 40))
        XCTAssertEqual(result.trace.executionPath, .mlxDirect)
        XCTAssertEqual(result.trace.inputTokenCount, 120)
        XCTAssertEqual(result.trace.outputTokenCount, 40)
        XCTAssertEqual(result.trace.tokensPerSecond, 55)
        XCTAssertNotNil(result.trace.rawOutput)
    }

    func testInterpretStripsCodeFence() async throws {
        let engine = StubLocalEngine(
            output: #"```json\n{"intent":"no_action","operations":[]}\n```"#
        )
        let provider = try makeProvider(engine: engine)
        let result = try await provider.interpret(text: "今天没花钱", context: makeContext(), requestID: UUID())
        XCTAssertEqual(result.response.intent, .noAction)
    }

    func testInterpretRejectsMalformedOutputWithTrace() async throws {
        let engine = StubLocalEngine(output: "不是 JSON")
        let provider = try makeProvider(engine: engine)
        do {
            _ = try await provider.interpret(text: "午饭32", context: makeContext(), requestID: UUID())
            XCTFail("应抛错")
        } catch let error as AIProviderError {
            guard case .malformedResponse(let rawResponse, let trace) = error else {
                return XCTFail("错误类型不对：\(error)")
            }
            XCTAssertEqual(rawResponse, "不是 JSON")
            XCTAssertEqual(trace?.rawOutput, "不是 JSON")
            XCTAssertEqual(trace?.executionPath, .mlxDirect)
        }
    }

    func testInterpretRejectsUnknownCategoryWithTrace() async throws {
        let engine = StubLocalEngine(
            output: #"{"intent":"create","operations":[{"action":"create","type":"expense","amount":"32","category_name":"不存在的分类"}]}"#
        )
        let provider = try makeProvider(engine: engine)
        do {
            _ = try await provider.interpret(text: "午饭32", context: makeContext(), requestID: UUID())
            XCTFail("应抛错")
        } catch let error as AIProviderError {
            guard case .malformedResponse(_, let trace) = error else {
                return XCTFail("错误类型不对：\(error)")
            }
            XCTAssertNotNil(trace?.rawOutput)
        }
    }

    func testInterpretSurfacesEngineFailureAsLocalUnavailable() async throws {
        let engine = StubLocalEngine(error: LocalInferenceError.notLoaded)
        let provider = try makeProvider(engine: engine)
        do {
            _ = try await provider.interpret(text: "午饭32", context: makeContext(), requestID: UUID())
            XCTFail("应抛错")
        } catch let error as AIProviderError {
            guard case .localUnavailable(let message, let trace) = error else {
                return XCTFail("错误类型不对：\(error)")
            }
            XCTAssertTrue(message.contains("尚未加载"))
            XCTAssertEqual(trace?.executionPath, .mlxDirect)
        }
    }

    func testInterpretPropagatesCancellation() async throws {
        let engine = StubLocalEngine(error: CancellationError())
        let provider = try makeProvider(engine: engine)
        do {
            _ = try await provider.interpret(text: "午饭32", context: makeContext(), requestID: UUID())
            XCTFail("应抛错")
        } catch is CancellationError {
            // 取消必须原样向上传播，不能变成 localUnavailable
        }
    }

    func testExtractJSONHandlesFenceAndSurroundingText() {
        XCTAssertEqual(
            QwenLocalProvider.extractJSON(from: #"```json\n{"a":1}\n```"#),
            #"{"a":1}"#
        )
        XCTAssertEqual(
            QwenLocalProvider.extractJSON(from: #"前缀 {"a":1} 后缀"#),
            #"{"a":1}"#
        )
        XCTAssertEqual(
            QwenLocalProvider.extractJSON(from: "  纯文本  "),
            "纯文本"
        )
    }
}

@MainActor
final class LocalRuntimeCoordinatorTests: XCTestCase {
    private func makeInstalledFixture() throws -> (StoreFixture, LocalModelManifest) {
        let fixture = try StoreFixture()
        let payload = Data("fake-model".utf8)
        let manifest = makeManifest(id: "runtime-test-model", payload: payload)
        let staging = try fixture.store.prepareStaging(for: manifest)
        let fileURL = try fixture.store.artifactURL(
            relativePath: manifest.files[0].relativePath,
            in: staging
        )
        try payload.write(to: fileURL)
        try fixture.store.install(manifest, from: staging)
        return (fixture, manifest)
    }

    func testSerialGenerationNeverRunsConcurrently() async throws {
        let (fixture, manifest) = try makeInstalledFixture()
        let engine = StubLocalEngine(output: "ok", delayMilliseconds: 60)
        let runtime = LocalRuntimeCoordinator(engine: engine, store: fixture.store)

        async let first = runtime.generate(systemPrompt: "s", userInput: "一", manifest: manifest)
        async let second = runtime.generate(systemPrompt: "s", userInput: "二", manifest: manifest)
        let results = try await [first, second]

        XCTAssertEqual(results.count, 2)
        let maxConcurrent = await engine.maxConcurrentGenerations
        let generateCount = await engine.generateCallCount
        XCTAssertEqual(maxConcurrent, 1)
        XCTAssertEqual(generateCount, 2)
    }

    func testEnsureLoadedRequiresInstalledModel() async throws {
        let fixture = try StoreFixture()
        let engine = StubLocalEngine(output: "ok")
        let runtime = LocalRuntimeCoordinator(engine: engine, store: fixture.store)
        let manifest = makeManifest(id: "not-installed-model", payload: Data("x".utf8))

        do {
            _ = try await runtime.generate(systemPrompt: "s", userInput: "一", manifest: manifest)
            XCTFail("应抛错")
        } catch let error as LocalInferenceError {
            guard case .modelDirectoryMissing = error else {
                return XCTFail("错误类型不对：\(error)")
            }
        }
    }

    func testLoadIsIdempotentForSameManifest() async throws {
        let (fixture, manifest) = try makeInstalledFixture()
        let engine = StubLocalEngine(output: "ok")
        let runtime = LocalRuntimeCoordinator(engine: engine, store: fixture.store)

        _ = try await runtime.generate(systemPrompt: "s", userInput: "一", manifest: manifest)
        _ = try await runtime.generate(systemPrompt: "s", userInput: "二", manifest: manifest)
        _ = try await runtime.generate(systemPrompt: "s", userInput: "三", manifest: manifest)

        let loadCount = await engine.loadCallCount
        let generateCount = await engine.generateCallCount
        XCTAssertEqual(loadCount, 1)
        XCTAssertEqual(generateCount, 3)
    }

    func testPrepareForDeletionUnloadsAndIdle() async throws {
        let (fixture, manifest) = try makeInstalledFixture()
        let engine = StubLocalEngine(output: "ok", delayMilliseconds: 20)
        let runtime = LocalRuntimeCoordinator(engine: engine, store: fixture.store)

        _ = try await runtime.generate(systemPrompt: "s", userInput: "一", manifest: manifest)
        let unloadCountBefore = await engine.unloadCallCount
        XCTAssertEqual(unloadCountBefore, 0)

        await runtime.prepareForDeletion(manifest)
        let unloadCountAfter = await engine.unloadCallCount
        XCTAssertEqual(unloadCountAfter, 1)

        try fixture.store.removeInstallation(for: manifest)
        do {
            _ = try await runtime.generate(systemPrompt: "s", userInput: "再试", manifest: manifest)
            XCTFail("删除后不应能生成")
        } catch is LocalInferenceError {
            // 预期：安装已被删除，无法再次加载
        }
    }

    func testUnloadReleasesEngine() async throws {
        let (fixture, manifest) = try makeInstalledFixture()
        let engine = StubLocalEngine(output: "ok")
        let runtime = LocalRuntimeCoordinator(engine: engine, store: fixture.store)

        _ = try await runtime.generate(systemPrompt: "s", userInput: "一", manifest: manifest)
        await runtime.unload()
        let unloadCount = await engine.unloadCallCount
        XCTAssertEqual(unloadCount, 1)
    }
}

/// 可编程的本地引擎桩，不依赖真实模型权重。
actor StubLocalEngine: LocalInferenceEngine {
    nonisolated let executionPath: ExecutionPath

    private let output: String
    private let scriptedError: Error?
    private let delayNanoseconds: UInt64
    private let inputTokenCount: Int?
    private let outputTokenCount: Int?
    private let tokensPerSecond: Double?

    private(set) var loadCallCount = 0
    private(set) var unloadCallCount = 0
    private(set) var generateCallCount = 0
    private(set) var maxConcurrentGenerations = 0
    private var activeGenerations = 0

    init(
        output: String = "",
        error: Error? = nil,
        delayMilliseconds: Int = 0,
        executionPath: ExecutionPath = .mlxDirect,
        inputTokenCount: Int? = nil,
        outputTokenCount: Int? = nil,
        tokensPerSecond: Double? = nil
    ) {
        self.output = output
        scriptedError = error
        delayNanoseconds = UInt64(max(0, delayMilliseconds)) * 1_000_000
        self.executionPath = executionPath
        self.inputTokenCount = inputTokenCount
        self.outputTokenCount = outputTokenCount
        self.tokensPerSecond = tokensPerSecond
    }

    func load(modelDirectory: URL) async throws {
        loadCallCount += 1
    }

    func generate(systemPrompt: String, userInput: String) async throws -> LocalGenerationResult {
        if let scriptedError { throw scriptedError }
        activeGenerations += 1
        maxConcurrentGenerations = max(maxConcurrentGenerations, activeGenerations)
        if delayNanoseconds > 0 {
            try? await Task.sleep(nanoseconds: delayNanoseconds)
        }
        activeGenerations -= 1
        generateCallCount += 1
        return LocalGenerationResult(
            output: output,
            inputTokenCount: inputTokenCount,
            outputTokenCount: outputTokenCount,
            latencyMilliseconds: 1,
            timeToFirstTokenMilliseconds: nil,
            tokensPerSecond: tokensPerSecond
        )
    }

    func unload() async {
        unloadCallCount += 1
    }
}
