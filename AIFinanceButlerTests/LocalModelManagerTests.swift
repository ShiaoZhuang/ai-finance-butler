import XCTest
@testable import AIFinanceButler

final class LocalModelManagerTests: XCTestCase {
    func testHuggingFaceSourceResumesWithRangeIntoExistingPartialFile() async throws {
        let completePayload = Data("abcdef".utf8)
        let manifest = makeManifest(id: "range-model", payload: completePayload)
        let file = try XCTUnwrap(manifest.files.first)
        let fixture = try StoreFixture()
        let partial = fixture.root.appendingPathComponent("range.partial")
        try Data("abc".utf8).write(to: partial)
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [ModelArtifactURLProtocol.self]
        ModelArtifactURLProtocol.handler = { request in
            XCTAssertEqual(request.url?.absoluteString, "https://models.test/tests/range-model/resolve/\(manifest.revisionSHA)/model.bin")
            XCTAssertEqual(request.value(forHTTPHeaderField: "Range"), "bytes=3-")
            return StubArtifactResponse(
                statusCode: 206,
                headers: ["Content-Range": "bytes 3-5/6"],
                data: Data("def".utf8)
            )
        }
        defer { ModelArtifactURLProtocol.handler = nil }
        let source = HuggingFaceArtifactSource(
            baseURL: URL(string: "https://models.test")!,
            configuration: configuration
        )

        let result = try await source.download(
            file: file,
            manifest: manifest,
            to: partial,
            resumeFromByte: 3,
            progress: { _ in }
        )

        XCTAssertEqual(result, ModelArtifactDownloadResult(bytesOnDisk: 6, resumedFromByte: 3))
        XCTAssertEqual(try Data(contentsOf: partial), completePayload)
    }

    func testHuggingFaceSourceRejectsServerThatIgnoresRange() async throws {
        let payload = Data("abcdef".utf8)
        let manifest = makeManifest(id: "ignored-range-model", payload: payload)
        let fixture = try StoreFixture()
        let partial = fixture.root.appendingPathComponent("ignored-range.partial")
        try Data("abc".utf8).write(to: partial)
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [ModelArtifactURLProtocol.self]
        ModelArtifactURLProtocol.handler = { _ in
            StubArtifactResponse(statusCode: 200, headers: [:], data: Data("def".utf8))
        }
        defer { ModelArtifactURLProtocol.handler = nil }
        let source = HuggingFaceArtifactSource(
            baseURL: URL(string: "https://models.test")!,
            configuration: configuration
        )

        do {
            _ = try await source.download(
                file: try XCTUnwrap(manifest.files.first),
                manifest: manifest,
                to: partial,
                resumeFromByte: 3,
                progress: { _ in }
            )
            XCTFail("忽略 Range 的响应必须失败")
        } catch {
            XCTAssertEqual(
                error as? ModelArtifactSourceError,
                .rangeNotHonored(expectedOffset: 3)
            )
        }
    }

    func testManagerPauseResumeInstallAndRestartRecognition() async throws {
        let payload = Data(repeating: 0x5a, count: 128)
        let manifest = makeManifest(id: "resumable-model", payload: payload)
        let catalog = try LocalModelCatalog(manifests: [manifest])
        let fixture = try StoreFixture()
        let source = RecordingArtifactSource(payloads: ["model.bin": payload], chunkSize: 1, delayNanoseconds: 2_000_000)
        let manager = LocalModelManager(
            catalog: catalog,
            store: fixture.store,
            artifactSource: source,
            capacityProvider: { Int64.max }
        )

        await manager.startDownload(modelID: manifest.id)
        _ = try await waitForState(manager: manager, modelID: manifest.id) { state in
            guard case .downloading(let progress) = state else { return false }
            return progress.downloadedBytes >= 4
        }
        await manager.pauseDownload(modelID: manifest.id)
        guard case .paused(let checkpoint) = await manager.currentState(for: manifest.id) else {
            return XCTFail("暂停后必须保留 checkpoint")
        }
        XCTAssertGreaterThan(checkpoint.downloadedBytes, 0)
        XCTAssertLessThan(checkpoint.downloadedBytes, Int64(payload.count))

        await manager.resumeDownload(modelID: manifest.id)
        await manager.waitForCurrentOperation(modelID: manifest.id)
        guard case .ready(let installation) = await manager.currentState(for: manifest.id) else {
            return XCTFail("续传后必须安装完成")
        }
        XCTAssertEqual(installation.logicalBytes, Int64(payload.count))
        let offsets = source.recordedResumeOffsets()
        XCTAssertEqual(offsets.first, 0)
        XCTAssertGreaterThan(offsets.last ?? 0, 0)

        await manager.cancelDownload(modelID: manifest.id)
        guard case .ready = await manager.currentState(for: manifest.id) else {
            return XCTFail("安装后的迟到取消不能产生孤儿模型")
        }
        XCTAssertNotNil(try fixture.store.installedModel(for: manifest))

        let restarted = LocalModelManager(
            catalog: catalog,
            store: try LocalModelStore(
                installedRoot: fixture.installedRoot,
                stagingRoot: fixture.stagingRoot
            ),
            artifactSource: source,
            capacityProvider: { Int64.max }
        )
        guard case .ready(let restored) = await restarted.refresh(modelID: manifest.id) else {
            return XCTFail("重启后必须从安装标记恢复 ready")
        }
        XCTAssertEqual(restored.revisionSHA, manifest.revisionSHA)
    }

    func testChecksumFailureDoesNotInstallAndClearsCorruptStaging() async throws {
        let expected = Data(repeating: 0x11, count: 32)
        let corrupt = Data(repeating: 0x22, count: 32)
        let manifest = makeManifest(id: "corrupt-model", payload: expected)
        let fixture = try StoreFixture()
        let source = RecordingArtifactSource(payloads: ["model.bin": corrupt])
        let manager = LocalModelManager(
            catalog: try LocalModelCatalog(manifests: [manifest]),
            store: fixture.store,
            artifactSource: source,
            capacityProvider: { Int64.max }
        )

        await manager.startDownload(modelID: manifest.id)
        await manager.waitForCurrentOperation(modelID: manifest.id)

        guard case .failed = await manager.currentState(for: manifest.id) else {
            return XCTFail("校验失败必须进入 failed")
        }
        XCTAssertNil(try fixture.store.installedModel(for: manifest))
        XCTAssertFalse(
            FileManager.default.fileExists(
                atPath: try fixture.store.stagingDirectory(for: manifest).path
            )
        )
    }

    func testInsufficientCapacityFailsBeforeStartingNetwork() async throws {
        let payload = Data("small".utf8)
        let manifest = makeManifest(id: "capacity-model", payload: payload)
        let source = RecordingArtifactSource(payloads: ["model.bin": payload])
        let fixture = try StoreFixture()
        let manager = LocalModelManager(
            catalog: try LocalModelCatalog(manifests: [manifest]),
            store: fixture.store,
            artifactSource: source,
            capacityProvider: { 0 }
        )

        await manager.startDownload(modelID: manifest.id)
        await manager.waitForCurrentOperation(modelID: manifest.id)

        guard case .failed(let failure) = await manager.currentState(for: manifest.id) else {
            return XCTFail("空间不足必须失败")
        }
        XCTAssertTrue(failure.recoverable)
        XCTAssertTrue(source.recordedResumeOffsets().isEmpty)
    }

    func testCancelRemovesPartialDownload() async throws {
        let payload = Data(repeating: 0x4c, count: 128)
        let manifest = makeManifest(id: "cancel-model", payload: payload)
        let fixture = try StoreFixture()
        let manager = LocalModelManager(
            catalog: try LocalModelCatalog(manifests: [manifest]),
            store: fixture.store,
            artifactSource: RecordingArtifactSource(
                payloads: ["model.bin": payload],
                chunkSize: 1,
                delayNanoseconds: 2_000_000
            ),
            capacityProvider: { Int64.max }
        )

        await manager.startDownload(modelID: manifest.id)
        _ = try await waitForState(manager: manager, modelID: manifest.id) { state in
            guard case .downloading(let progress) = state else { return false }
            return progress.downloadedBytes > 0
        }
        await manager.cancelDownload(modelID: manifest.id)

        let finalState = await manager.currentState(for: manifest.id)
        XCTAssertEqual(finalState, .notInstalled)
        XCTAssertFalse(
            FileManager.default.fileExists(
                atPath: try fixture.store.stagingDirectory(for: manifest).path
            )
        )
    }
}

private func waitForState(
    manager: LocalModelManager,
    modelID: String,
    predicate: (LocalModelState) -> Bool
) async throws -> LocalModelState {
    for _ in 0..<300 {
        let state = await manager.currentState(for: modelID)
        if predicate(state) { return state }
        try await Task.sleep(nanoseconds: 5_000_000)
    }
    throw WaitError.timedOut
}

private enum WaitError: Error {
    case timedOut
}

private final class RecordingArtifactSource: ModelArtifactSource, @unchecked Sendable {
    private let payloads: [String: Data]
    private let chunkSize: Int
    private let delayNanoseconds: UInt64
    private let lock = NSLock()
    private var resumeOffsets: [Int64] = []

    init(
        payloads: [String: Data],
        chunkSize: Int = 4_096,
        delayNanoseconds: UInt64 = 0
    ) {
        self.payloads = payloads
        self.chunkSize = chunkSize
        self.delayNanoseconds = delayNanoseconds
    }

    func recordedResumeOffsets() -> [Int64] {
        lock.withLock { resumeOffsets }
    }

    func download(
        file: LocalModelFile,
        manifest: LocalModelManifest,
        to partialFileURL: URL,
        resumeFromByte: Int64,
        progress: @escaping @Sendable (Int64) -> Void
    ) async throws -> ModelArtifactDownloadResult {
        guard let payload = payloads[file.relativePath] else {
            throw URLError(.fileDoesNotExist)
        }
        lock.withLock {
            resumeOffsets.append(resumeFromByte)
        }

        let fileManager = FileManager.default
        try fileManager.createDirectory(
            at: partialFileURL.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        if !fileManager.fileExists(atPath: partialFileURL.path) {
            _ = fileManager.createFile(atPath: partialFileURL.path, contents: nil)
        }
        let existingSize = Int64(
            try partialFileURL.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? -1
        )
        guard existingSize == resumeFromByte else {
            throw ModelArtifactSourceError.invalidResumeOffset(
                expected: resumeFromByte,
                actual: existingSize
            )
        }
        let handle = try FileHandle(forWritingTo: partialFileURL)
        defer { try? handle.close() }
        try handle.seekToEnd()

        var offset = Int(resumeFromByte)
        while offset < payload.count {
            try Task.checkCancellation()
            let end = min(payload.count, offset + chunkSize)
            try handle.write(contentsOf: payload.subdata(in: offset..<end))
            offset = end
            progress(Int64(offset))
            if delayNanoseconds > 0 {
                try await Task.sleep(nanoseconds: delayNanoseconds)
            }
        }
        return ModelArtifactDownloadResult(
            bytesOnDisk: Int64(offset),
            resumedFromByte: resumeFromByte
        )
    }
}

private struct StubArtifactResponse {
    let statusCode: Int
    let headers: [String: String]
    let data: Data
}

private final class ModelArtifactURLProtocol: URLProtocol {
    static var handler: ((URLRequest) throws -> StubArtifactResponse)?

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        do {
            let handler = try XCTUnwrap(Self.handler)
            let stub = try handler(request)
            let response = HTTPURLResponse(
                url: try XCTUnwrap(request.url),
                statusCode: stub.statusCode,
                httpVersion: "HTTP/1.1",
                headerFields: stub.headers
            )!
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            if !stub.data.isEmpty {
                client?.urlProtocol(self, didLoad: stub.data)
            }
            client?.urlProtocolDidFinishLoading(self)
        } catch {
            client?.urlProtocol(self, didFailWithError: error)
        }
    }

    override func stopLoading() {}
}
