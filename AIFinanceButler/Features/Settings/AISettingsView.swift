import SwiftUI

struct AISettingsView: View {
    @Environment(AppEnvironment.self) private var environment
    @State private var apiKey = ""
    @State private var testing = false
    @State private var message: String?

    var body: some View {
        @Bindable var settings = environment.settings
        Form {
            Section("服务") {
                Picker("模式", selection: $settings.providerMode) {
                    ForEach(AppSettings.ProviderMode.allCases) { Text($0.title).tag($0) }
                }
                if settings.providerMode == .automatic {
                    Toggle("允许自动回退到 DeepSeek", isOn: $settings.allowAutomaticCloudFallback)
                    Text("默认只尝试本地服务；开启后才可能把请求发送到云端。")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                if settings.providerMode == .automatic || settings.providerMode == .deepSeek {
                    TextField("服务地址", text: $settings.baseURL).textInputAutocapitalization(.never).autocorrectionDisabled()
                    TextField("模型", text: $settings.modelName).textInputAutocapitalization(.never).autocorrectionDisabled()
                    SecureField("DeepSeek API Key", text: $apiKey).textContentType(.password)
                    Button("保存 API Key", action: saveKey).disabled(apiKey.trimmingCharacters(in: .whitespaces).isEmpty)
                    Button {
                        Task { await testConnection() }
                    } label: {
                        HStack { Text("测试连通性"); if testing { Spacer(); ProgressView() } }
                    }.disabled(testing || apiKey.isEmpty)
                }
            }
#if DEBUG
            Section("本地模型 Debug") {
                NavigationLink {
                    LocalModelDebugView()
                } label: {
                    Label("Qwen 模型下载与校验", systemImage: "shippingbox")
                }
            }
#endif
            Section("确认策略") {
                Text("只有 schema 可解析、金额和日期合法、分类存在且类型一致、目标账目存在时才可能自动入账。删除始终要求确认；置信度本身不是放行依据。")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            Section("安全边界") {
                Text("个人开发模式将你的 Key 保存在 Keychain，但 App 仍可被逆向。正式发布必须改用自有后端代理和短期用户凭证。")
                    .font(.footnote).foregroundStyle(.secondary)
            }
        }
        .navigationTitle("AI 服务")
        .onAppear { apiKey = (try? environment.keychain.read(account: "api-key")) ?? "" }
        .alert("AI 服务", isPresented: Binding(get: { message != nil }, set: { if !$0 { message = nil } })) { Button("知道了", role: .cancel) {} } message: { Text(message ?? "") }
    }

    private func saveKey() {
        do { try environment.keychain.save(apiKey, account: "api-key"); message = "API Key 已保存到 Keychain" }
        catch { message = "保存失败：\(error.localizedDescription)" }
    }

    private func testConnection() async {
        testing = true
        defer { testing = false }
        do {
            try await ConnectivityTester.test(baseURL: environment.settings.baseURL, apiKey: apiKey)
            message = "连接成功"
        } catch { message = error.localizedDescription }
    }
}
