import Foundation
import Observation

@MainActor
@Observable
final class AppSettings {
    enum ProviderMode: String, CaseIterable, Identifiable {
        case demo
        case deepSeek
        var id: String { rawValue }
        var title: String { self == .demo ? "演示模式" : "DeepSeek" }
    }

    private let defaults: UserDefaults

    var providerMode: ProviderMode { didSet { defaults.set(providerMode.rawValue, forKey: "providerMode") } }
    var baseURL: String { didSet { defaults.set(baseURL, forKey: "baseURL") } }
    var modelName: String { didSet { defaults.set(modelName, forKey: "modelName") } }
    var retainOriginalInput: Bool { didSet { defaults.set(retainOriginalInput, forKey: "retainOriginalInput") } }
    var automaticPosting: Bool { didSet { defaults.set(automaticPosting, forKey: "automaticPosting") } }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        providerMode = ProviderMode(rawValue: defaults.string(forKey: "providerMode") ?? "") ?? .demo
        baseURL = defaults.string(forKey: "baseURL") ?? "https://api.deepseek.com"
        modelName = defaults.string(forKey: "modelName") ?? "deepseek-v4-flash"
        retainOriginalInput = defaults.object(forKey: "retainOriginalInput") as? Bool ?? false
        automaticPosting = defaults.object(forKey: "automaticPosting") as? Bool ?? true
    }
}
