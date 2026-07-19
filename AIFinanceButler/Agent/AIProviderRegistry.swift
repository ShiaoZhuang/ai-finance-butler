import Foundation

enum ProviderSelection: String, CaseIterable, Identifiable, Sendable, Equatable {
    case automatic
    case localQwen
    case appleSystem
    case deepSeek
    case demo

    var id: String { rawValue }

    var title: String {
        switch self {
        case .automatic: "自动选择"
        case .localQwen: "本地 Qwen"
        case .appleSystem: "Apple 系统模型"
        case .deepSeek: "DeepSeek"
        case .demo: "演示模式"
        }
    }
}

struct FallbackPolicy: Sendable, Equatable {
    var allowsAutomaticCloudFallback: Bool

    static let localOnly = FallbackPolicy(allowsAutomaticCloudFallback: false)

    func candidates(for selection: ProviderSelection) -> [ProviderSelection] {
        guard selection == .automatic else { return [selection] }
        var candidates: [ProviderSelection] = [.localQwen, .appleSystem]
        if allowsAutomaticCloudFallback { candidates.append(.deepSeek) }
        return candidates
    }
}

enum AIProviderRegistryError: LocalizedError, Equatable {
    case noAvailableProvider(selection: ProviderSelection, attempted: [ProviderSelection])

    var errorDescription: String? {
        switch self {
        case .noAvailableProvider(let selection, _):
            if selection == .automatic {
                return "当前没有可用的本地 AI；请先安装本地模型、选择 Apple 系统模型，或显式允许云端回退"
            }
            return "当前无法使用\(selection.title)，请在 AI 设置中选择可用服务"
        }
    }
}

@MainActor
final class AIProviderRegistry {
    struct Registration {
        let selection: ProviderSelection
        private let availability: () -> Bool
        private let factory: () throws -> any AIProvider

        init(
            selection: ProviderSelection,
            isAvailable: @escaping () -> Bool = { true },
            makeProvider: @escaping () throws -> any AIProvider
        ) {
            self.selection = selection
            availability = isAvailable
            factory = makeProvider
        }

        fileprivate var isAvailable: Bool { availability() }
        fileprivate func makeProvider() throws -> any AIProvider { try factory() }
    }

    struct Resolution: Sendable {
        let selection: ProviderSelection
        let provider: any AIProvider
    }

    private var registrations: [ProviderSelection: Registration]

    init(registrations: [Registration] = []) {
        self.registrations = registrations.reduce(into: [:]) { result, registration in
            result[registration.selection] = registration
        }
    }

    func register(_ registration: Registration) {
        registrations[registration.selection] = registration
    }

    func resolve(
        selection: ProviderSelection,
        fallbackPolicy: FallbackPolicy
    ) throws -> Resolution {
        let candidates = fallbackPolicy.candidates(for: selection)
        for candidate in candidates {
            guard let registration = registrations[candidate], registration.isAvailable else { continue }
            return Resolution(selection: candidate, provider: try registration.makeProvider())
        }
        throw AIProviderRegistryError.noAvailableProvider(selection: selection, attempted: candidates)
    }
}
