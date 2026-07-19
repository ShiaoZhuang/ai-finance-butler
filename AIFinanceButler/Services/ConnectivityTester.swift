import Foundation

enum ConnectivityTester {
    static func test(baseURL: String, apiKey: String) async throws {
        guard let base = URL(string: baseURL), base.scheme == "https" else { throw AIProviderError.invalidConfiguration }
        var request = URLRequest(url: base.appendingPathComponent("models"))
        request.timeoutInterval = 15
        request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        let (_, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw AIProviderError.malformedResponse() }
        guard 200..<300 ~= http.statusCode else { throw AIProviderError.rejected(http.statusCode) }
    }
}
