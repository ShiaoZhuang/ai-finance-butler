import CryptoKit
import XCTest
@testable import AIFinanceButler

final class LocalModelStoreTests: XCTestCase {
    func testProductionCatalogPinsAcceptedTwoBRevisionAndExactSize() throws {
        let manifest = try LocalModelCatalog.production.manifest(
            id: LocalModelManifest.qwen35TwoBMLX4Bit.id
        )

        XCTAssertEqual(manifest.upstreamModelID, "mlx-community/Qwen3.5-2B-MLX-4bit")
        XCTAssertEqual(manifest.revisionSHA, "93760be4f1f69842a46bc13dbdc0f19e291392a3")
        XCTAssertEqual(manifest.expectedDownloadBytes, 1_749_079_691)
        XCTAssertEqual(manifest.files.reduce(0) { $0 + $1.byteCount }, manifest.expectedDownloadBytes)
        XCTAssertNoThrow(try manifest.validate())
    }

    func testManifestRejectsTraversalAndFloatingRevision() {
        let payload = Data("model".utf8)
        var manifest = makeManifest(id: "unsafe-model", payload: payload)
        manifest = copiedManifest(manifest, revisionSHA: "main")
        XCTAssertThrowsError(try manifest.validate()) { error in
            XCTAssertEqual(error as? LocalModelPathError, .invalidRevision("main"))
        }

        manifest = copiedManifest(
            makeManifest(id: "unsafe-model", payload: payload),
            files: [
                LocalModelFile(
                    relativePath: "../model.bin",
                    byteCount: Int64(payload.count),
                    sha256: digest(payload)
                )
            ]
        )
        XCTAssertThrowsError(try manifest.validate()) { error in
            XCTAssertEqual(error as? LocalModelPathError, .unsafeRelativePath("../model.bin"))
        }
    }

    func testChecksumFailureCannotInstall() throws {
        let fixture = try StoreFixture()
        let expected = Data("expected".utf8)
        let manifest = makeManifest(id: "checksum-model", payload: expected)
        let staging = try fixture.store.prepareStaging(for: manifest)
        let fileURL = try fixture.store.artifactURL(relativePath: "model.bin", in: staging)
        try Data("corrupt!".utf8).write(to: fileURL)

        XCTAssertThrowsError(try fixture.store.install(manifest, from: staging)) { error in
            guard case .checksumMismatch(let path, _, _) = error as? LocalModelStoreError else {
                return XCTFail("应返回 checksumMismatch，实际为 \(error)")
            }
            XCTAssertEqual(path, "model.bin")
        }
        XCTAssertNil(try fixture.store.installedModel(for: manifest))
    }

    func testAtomicInstallIsRecognizedAfterStoreRestart() throws {
        let fixture = try StoreFixture()
        let payload = Data("restart-safe-model".utf8)
        let manifest = makeManifest(id: "restart-model", payload: payload)
        let installation = try install(manifest, payload: payload, in: fixture.store)

        XCTAssertEqual(installation.logicalBytes, Int64(payload.count))
        XCTAssertGreaterThanOrEqual(installation.allocatedBytes, installation.logicalBytes)

        let restartedStore = try LocalModelStore(
            installedRoot: fixture.installedRoot,
            stagingRoot: fixture.stagingRoot
        )
        let restored = try XCTUnwrap(restartedStore.installedModel(for: manifest))
        XCTAssertEqual(restored.modelID, manifest.id)
        XCTAssertEqual(restored.revisionSHA, manifest.revisionSHA)
        XCTAssertEqual(restored.logicalBytes, Int64(payload.count))
    }

    func testDeleteRemovesOnlyRequestedModelRevision() throws {
        let fixture = try StoreFixture()
        let firstPayload = Data("first".utf8)
        let secondPayload = Data("second".utf8)
        let first = makeManifest(id: "first-model", payload: firstPayload)
        let second = makeManifest(id: "second-model", payload: secondPayload)
        _ = try install(first, payload: firstPayload, in: fixture.store)
        _ = try install(second, payload: secondPayload, in: fixture.store)

        try fixture.store.removeInstallation(for: first)

        XCTAssertNil(try fixture.store.installedModel(for: first))
        XCTAssertNotNil(try fixture.store.installedModel(for: second))
    }

    func testStoreRejectsSymbolicLinkInStaging() throws {
        let fixture = try StoreFixture()
        let payload = Data("linked".utf8)
        let manifest = makeManifest(id: "linked-model", payload: payload)
        let staging = try fixture.store.prepareStaging(for: manifest)
        let external = fixture.root.appendingPathComponent("external.bin")
        try payload.write(to: external)
        let artifact = try fixture.store.artifactURL(relativePath: "model.bin", in: staging)
        try FileManager.default.createSymbolicLink(at: artifact, withDestinationURL: external)

        XCTAssertThrowsError(try fixture.store.verifyFiles(for: manifest, in: staging)) { error in
            XCTAssertEqual(error as? LocalModelStoreError, .symbolicLink("model.bin"))
        }
    }

    func testStoreRejectsSymbolicLinkParentAndHiddenUnexpectedFile() throws {
        let fixture = try StoreFixture()
        let payload = Data("nested".utf8)
        let nestedManifest = makeManifest(
            id: "nested-model",
            payload: payload,
            filename: "nested/model.bin"
        )
        let staging = try fixture.store.stagingDirectory(for: nestedManifest)
        try FileManager.default.createDirectory(at: staging, withIntermediateDirectories: true)
        let externalDirectory = fixture.root.appendingPathComponent("external", isDirectory: true)
        try FileManager.default.createDirectory(at: externalDirectory, withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(
            at: staging.appendingPathComponent("nested"),
            withDestinationURL: externalDirectory
        )

        XCTAssertThrowsError(
            try fixture.store.artifactURL(relativePath: "nested/model.bin", in: staging)
        ) { error in
            XCTAssertEqual(error as? LocalModelStoreError, .symbolicLink("nested"))
        }

        let plainManifest = makeManifest(id: "hidden-file-model", payload: payload)
        let plainStaging = try fixture.store.prepareStaging(for: plainManifest)
        let declared = try fixture.store.artifactURL(relativePath: "model.bin", in: plainStaging)
        try payload.write(to: declared)
        try Data("surprise".utf8).write(
            to: plainStaging.appendingPathComponent(".unexpected")
        )
        XCTAssertThrowsError(
            try fixture.store.verifyFiles(for: plainManifest, in: plainStaging)
        ) { error in
            XCTAssertEqual(error as? LocalModelStoreError, .unexpectedFile(".unexpected"))
        }
    }
}

func makeManifest(
    id: String,
    payload: Data,
    filename: String = "model.bin"
) -> LocalModelManifest {
    LocalModelManifest(
        id: id,
        displayName: id,
        upstreamModelID: "tests/\(id)",
        artifactSource: .huggingFace,
        revisionSHA: String(repeating: "a", count: 40),
        quantization: "test",
        license: "test",
        expectedDownloadBytes: Int64(payload.count),
        expectedInstalledBytes: Int64(payload.count),
        minimumOS: "26.0",
        supportedLanguages: ["zh-Hans"],
        capabilities: [.textGeneration],
        files: [
            LocalModelFile(
                relativePath: filename,
                byteCount: Int64(payload.count),
                sha256: digest(payload)
            )
        ],
        promptTemplateVersion: "test-prompt",
        schemaVersion: "1.0"
    )
}

func digest(_ data: Data) -> String {
    SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
}

private func copiedManifest(
    _ manifest: LocalModelManifest,
    revisionSHA: String? = nil,
    files: [LocalModelFile]? = nil
) -> LocalModelManifest {
    LocalModelManifest(
        id: manifest.id,
        displayName: manifest.displayName,
        upstreamModelID: manifest.upstreamModelID,
        artifactSource: manifest.artifactSource,
        revisionSHA: revisionSHA ?? manifest.revisionSHA,
        quantization: manifest.quantization,
        license: manifest.license,
        expectedDownloadBytes: manifest.expectedDownloadBytes,
        expectedInstalledBytes: manifest.expectedInstalledBytes,
        minimumOS: manifest.minimumOS,
        supportedLanguages: manifest.supportedLanguages,
        capabilities: manifest.capabilities,
        files: files ?? manifest.files,
        promptTemplateVersion: manifest.promptTemplateVersion,
        schemaVersion: manifest.schemaVersion
    )
}

@discardableResult
private func install(
    _ manifest: LocalModelManifest,
    payload: Data,
    in store: LocalModelStore
) throws -> LocalModelInstallation {
    let staging = try store.prepareStaging(for: manifest)
    let fileURL = try store.artifactURL(relativePath: manifest.files[0].relativePath, in: staging)
    try payload.write(to: fileURL)
    return try store.install(manifest, from: staging)
}

struct StoreFixture {
    let root: URL
    let installedRoot: URL
    let stagingRoot: URL
    let store: LocalModelStore

    init() throws {
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("LocalModelTests-\(UUID().uuidString)", isDirectory: true)
        installedRoot = root.appendingPathComponent("installed", isDirectory: true)
        stagingRoot = root.appendingPathComponent("staging", isDirectory: true)
        store = try LocalModelStore(installedRoot: installedRoot, stagingRoot: stagingRoot)
    }
}
