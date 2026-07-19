import XCTest
@testable import AIFinanceButler

@MainActor
final class ProviderRegistryTests: XCTestCase {
    func testLegacyProviderModesMigrateWithoutChangingSelection() {
        for legacyMode in [ProviderSelection.demo, .deepSeek] {
            let suite = "ProviderRegistryTests.\(UUID().uuidString)"
            let defaults = UserDefaults(suiteName: suite)!
            defer { defaults.removePersistentDomain(forName: suite) }
            defaults.set(legacyMode.rawValue, forKey: "providerMode")

            let settings = AppSettings(defaults: defaults)

            XCTAssertEqual(settings.providerMode, legacyMode)
        }
    }

    func testNewInstallDefaultsToAutomaticWithoutCloudFallback() {
        let suite = "ProviderRegistryTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }

        let settings = AppSettings(defaults: defaults)

        XCTAssertEqual(settings.providerMode, .automatic)
        XCTAssertFalse(settings.fallbackPolicy.allowsAutomaticCloudFallback)
    }

    func testUnknownLegacyModeMigratesToAutomatic() {
        let suite = "ProviderRegistryTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set("legacy-provider", forKey: "providerMode")

        let settings = AppSettings(defaults: defaults)

        XCTAssertEqual(settings.providerMode, .automatic)
        XCTAssertEqual(defaults.string(forKey: "providerMode"), ProviderSelection.automatic.rawValue)
    }

    func testAutomaticSelectionUsesCloudOnlyWhenExplicitlyAllowed() throws {
        let registry = AIProviderRegistry(registrations: [
            .init(selection: .deepSeek) { MockAIProvider() }
        ])

        XCTAssertThrowsError(
            try registry.resolve(selection: .automatic, fallbackPolicy: .localOnly)
        ) { error in
            XCTAssertEqual(
                error as? AIProviderRegistryError,
                .noAvailableProvider(selection: .automatic, attempted: [.localQwen, .appleSystem])
            )
        }

        let resolution = try registry.resolve(
            selection: .automatic,
            fallbackPolicy: FallbackPolicy(allowsAutomaticCloudFallback: true)
        )
        XCTAssertEqual(resolution.selection, .deepSeek)
    }

    func testManualLocalSelectionNeverFallsBackToCloud() {
        let registry = AIProviderRegistry(registrations: [
            .init(selection: .deepSeek) { MockAIProvider() }
        ])

        XCTAssertThrowsError(
            try registry.resolve(
                selection: .localQwen,
                fallbackPolicy: FallbackPolicy(allowsAutomaticCloudFallback: true)
            )
        ) { error in
            XCTAssertEqual(
                error as? AIProviderRegistryError,
                .noAvailableProvider(selection: .localQwen, attempted: [.localQwen])
            )
        }
    }

    func testMockKeepsRawOutputInTraceInsteadOfBusinessDTO() async throws {
        let ledger = try TestLedger()
        let context = try AgentContextBuilder(repository: ledger.repository).build()

        let result = try await MockAIProvider().interpret(
            text: "午饭32",
            context: context,
            requestID: UUID()
        )

        XCTAssertEqual(result.response.intent, .create)
        XCTAssertEqual(result.trace.providerID, "mock")
        XCTAssertEqual(result.trace.executionPath, .mock)
        let rawOutput = try XCTUnwrap(result.trace.rawOutput)
        XCTAssertEqual(try DeepSeekProvider.decodeContent(rawOutput), result.response)
        let encodedDTO = try JSONEncoder().encode(result.response)
        XCTAssertFalse(String(decoding: encodedDTO, as: UTF8.self).contains("rawAPIResponse"))
    }
}
