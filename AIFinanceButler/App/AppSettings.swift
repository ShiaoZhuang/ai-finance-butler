import Foundation
import Observation

@MainActor
@Observable
final class AppSettings {
    typealias ProviderMode = ProviderSelection

    private let defaults: UserDefaults

    var providerMode: ProviderMode { didSet { defaults.set(providerMode.rawValue, forKey: "providerMode") } }
    var baseURL: String { didSet { defaults.set(baseURL, forKey: "baseURL") } }
    var modelName: String { didSet { defaults.set(modelName, forKey: "modelName") } }
    var allowAutomaticCloudFallback: Bool { didSet { defaults.set(allowAutomaticCloudFallback, forKey: "allowAutomaticCloudFallback") } }
    var retainOriginalInput: Bool { didSet { defaults.set(retainOriginalInput, forKey: "retainOriginalInput") } }
    var automaticPosting: Bool { didSet { defaults.set(automaticPosting, forKey: "automaticPosting") } }

    var fallbackPolicy: FallbackPolicy {
        FallbackPolicy(allowsAutomaticCloudFallback: allowAutomaticCloudFallback)
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        let storedProviderMode = defaults.string(forKey: "providerMode")
        providerMode = storedProviderMode.flatMap(ProviderMode.init(rawValue:)) ?? .automatic
        baseURL = defaults.string(forKey: "baseURL") ?? "https://api.deepseek.com"
        modelName = defaults.string(forKey: "modelName") ?? "deepseek-v4-flash"
        allowAutomaticCloudFallback = defaults.object(forKey: "allowAutomaticCloudFallback") as? Bool ?? false
        retainOriginalInput = defaults.object(forKey: "retainOriginalInput") as? Bool ?? false
        automaticPosting = defaults.object(forKey: "automaticPosting") as? Bool ?? true
        if let storedProviderMode, ProviderMode(rawValue: storedProviderMode) == nil {
            defaults.set(ProviderMode.automatic.rawValue, forKey: "providerMode")
        }
    }
}
