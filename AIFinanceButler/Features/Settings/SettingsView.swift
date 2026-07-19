import SwiftUI
import SwiftData
import UniformTypeIdentifiers

struct SettingsView: View {
    @Environment(AppEnvironment.self) private var environment
    @State private var exportDocument: LedgerFileDocument?
    @State private var exportType: UTType = .json
    @State private var exportName = "AI财务管家备份"
    @State private var showExporter = false
    @State private var showImporter = false
    @State private var message: String?
    @State private var showClearConfirm = false
    @State private var showClearRawAPIConfirm = false
    @State private var storageUsage = SettingsStorageUsage()

    var body: some View {
        @Bindable var settings = environment.settings
        NavigationStack {
            List {
                Section("账本") {
                    NavigationLink("支出分类", destination: CategoryManagerView(kind: .expense))
                    NavigationLink("收入分类", destination: CategoryManagerView(kind: .income))
                }
                Section {
                    NavigationLink {
                        AISettingsView()
                    } label: {
                        HStack {
                            Label("AI 服务", systemImage: "sparkles")
                            Spacer()
                            Text(settings.providerMode.title).font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    Toggle("保留原始自然语言", isOn: $settings.retainOriginalInput)
                    Toggle("校验通过后自动入账", isOn: $settings.automaticPosting)
                } header: {
                    Text("AI 记账")
                } footer: {
                    Text("开启保留后，可在“明细页左上角筛选 → 对话记录”查看用户原话、实际发送文本和 API 原始返回，并可选择是否连同生成的明细一起删除。")
                }
                Section {
                    LabeledContent {
                        Text(storageUsage.localDataBytes.map(Self.formattedBytes) ?? "计算中…")
                            .foregroundStyle(.secondary)
                    } label: {
                        Label("本地数据与缓存", systemImage: "internaldrive")
                    }
                    LabeledContent {
                        VStack(alignment: .trailing, spacing: 2) {
                            Text(Self.formattedBytes(storageUsage.rawAPIResponses.bytes))
                            if storageUsage.rawAPIResponses.recordCount > 0 {
                                Text("\(storageUsage.rawAPIResponses.recordCount) 条")
                                    .font(.caption)
                            }
                        }
                        .foregroundStyle(.secondary)
                    } label: {
                        Label("API 原始返回", systemImage: "curlybraces.square")
                    }
                    Button(role: .destructive) {
                        showClearRawAPIConfirm = true
                    } label: {
                        Label("清除 API 原始返回", systemImage: "trash.slash")
                    }
                    .disabled(storageUsage.rawAPIResponses.recordCount == 0)

                    Button { prepareExport(json: true) } label: { Label("导出 JSON 完整备份", systemImage: "archivebox") }
                    Button { prepareExport(json: false) } label: { Label("导出 CSV 明细", systemImage: "tablecells") }
                    Button { showImporter = true } label: { Label("导入 JSON 备份", systemImage: "square.and.arrow.down") }
                    Button { loadDemo() } label: { Label("载入演示数据", systemImage: "wand.and.stars") }
                    Button(role: .destructive) { showClearConfirm = true } label: { Label("清空全部账目", systemImage: "trash") }
                } header: {
                    Text("数据")
                } footer: {
                    Text("本地数据与缓存包含账本数据库、文档和缓存文件的实际占用。清除 API 原始返回不会删除用户原话、处理状态、实际发送文本或账目；数据库已分配空间会优先供后续数据复用。")
                }
                Section("偏好") {
                    LabeledContent("默认币种", value: "CNY · 人民币")
                    LabeledContent("周起始日", value: Calendar.current.firstWeekday == 2 ? "星期一" : "跟随系统")
                }
                Section("隐私与关于") {
                    NavigationLink("隐私说明") {
                        PrivacyView()
                    }
                    LabeledContent("版本", value: Self.appVersion)
                }
            }
            .navigationTitle("设置")
            .task { refreshStorageUsage() }
            .fileExporter(isPresented: $showExporter, document: exportDocument, contentType: exportType, defaultFilename: exportName) { result in
                if case .failure(let error) = result { message = error.localizedDescription }
            }
            .fileImporter(isPresented: $showImporter, allowedContentTypes: [.json]) { result in importFile(result) }
            .alert("提示", isPresented: Binding(get: { message != nil }, set: { if !$0 { message = nil } })) {
                Button("知道了", role: .cancel) {}
            } message: { Text(message ?? "") }
            .confirmationDialog("此操作会永久删除全部账目，分类和设置会保留。", isPresented: $showClearConfirm, titleVisibility: .visible) {
                Button("永久删除", role: .destructive, action: clearTransactions)
                Button("取消", role: .cancel) {}
            }
            .confirmationDialog("清除所有 API 原始返回？", isPresented: $showClearRawAPIConfirm, titleVisibility: .visible) {
                Button("清除 \(storageUsage.rawAPIResponses.recordCount) 条原始返回", role: .destructive, action: clearRawAPIResponses)
                Button("取消", role: .cancel) {}
            } message: {
                Text("只删除 API 返回正文。用户原话、处理状态、实际发送文本和已生成账目都会保留。")
            }
        }
    }

    private func prepareExport(json: Bool) {
        do {
            exportType = json ? .json : .commaSeparatedText
            exportName = json ? "AI财务管家-备份" : "AI财务管家-明细"
            let data = try json ? BackupService.json(repository: environment.repository) : BackupService.csv(repository: environment.repository)
            exportDocument = LedgerFileDocument(data: data, type: exportType)
            showExporter = true
        } catch { message = error.localizedDescription }
    }

    private func importFile(_ result: Result<URL, Error>) {
        do {
            let url = try result.get()
            let accessing = url.startAccessingSecurityScopedResource()
            defer { if accessing { url.stopAccessingSecurityScopedResource() } }
            let count = try BackupService.importJSON(Data(contentsOf: url), context: environment.container.mainContext)
            message = count == 0 ? "没有发现新的账目" : "已导入 \(count) 笔账目"
            refreshStorageUsage()
        } catch { message = error.localizedDescription }
    }

    private func loadDemo() {
        do {
            try DemoData.loadIfEmpty(repository: environment.repository)
            refreshStorageUsage()
            message = "演示数据已载入"
        }
        catch { message = error.localizedDescription }
    }

    private func clearTransactions() {
        do {
            let items = try environment.container.mainContext.fetch(FetchDescriptor<LedgerTransaction>())
            items.forEach(environment.container.mainContext.delete)
            try environment.container.mainContext.save()
            refreshStorageUsage()
            message = "账目已清空"
        } catch { message = error.localizedDescription }
    }

    private func clearRawAPIResponses() {
        do {
            let cleared = try environment.repository.clearRawAPIResponses()
            refreshStorageUsage()
            message = cleared.recordCount == 0
                ? "没有可清除的 API 原始返回"
                : "已清除 \(cleared.recordCount) 条 API 原始返回，释放内容 \(Self.formattedBytes(cleared.bytes))"
        } catch {
            message = error.localizedDescription
        }
    }

    private func refreshStorageUsage() {
        do {
            storageUsage.rawAPIResponses = try environment.repository.rawAPIResponseStorage()
            storageUsage.localDataBytes = LocalStorageMeter.allocatedBytes()
        } catch {
            message = error.localizedDescription
        }
    }

    private static func formattedBytes(_ value: Int64) -> String {
        guard value > 0 else { return "0 KB" }
        return ByteCountFormatter.string(fromByteCount: value, countStyle: .file)
    }

    private static var appVersion: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.0.0"
    }
}

private struct SettingsStorageUsage {
    var localDataBytes: Int64?
    var rawAPIResponses = RawAPIResponseStorage()
}

private enum LocalStorageMeter {
    static func allocatedBytes(fileManager: FileManager = .default) -> Int64 {
        let roots = [
            fileManager.urls(for: .applicationSupportDirectory, in: .userDomainMask).first,
            fileManager.urls(for: .cachesDirectory, in: .userDomainMask).first,
            fileManager.urls(for: .documentDirectory, in: .userDomainMask).first
        ].compactMap { $0 }

        let keys: [URLResourceKey] = [.isRegularFileKey, .totalFileAllocatedSizeKey, .fileAllocatedSizeKey]
        return roots.reduce(into: Int64(0)) { total, root in
            guard let enumerator = fileManager.enumerator(
                at: root,
                includingPropertiesForKeys: keys,
                options: [.skipsHiddenFiles, .skipsPackageDescendants]
            ) else { return }
            for case let fileURL as URL in enumerator {
                guard let values = try? fileURL.resourceValues(forKeys: Set(keys)),
                      values.isRegularFile == true else { continue }
                total += Int64(values.totalFileAllocatedSize ?? values.fileAllocatedSize ?? 0)
            }
        }
    }
}

private struct PrivacyView: View {
    var body: some View {
        List {
            Section("本地优先") {
                Text("账目保存在设备的 SwiftData 数据库中。手动记账、编辑、图表和导出在离线状态下仍可使用。")
            }
            Section("AI 最小化传输") {
                Text("使用 DeepSeek 时，仅发送当前输入、启用分类、当前时间设置与最多 10 条最近账目摘要；不会上传整个账本。API Key 仅保存在系统 Keychain。")
            }
            Section("本机调试记录") {
                Text("打开“保留原始自然语言”后，用户原话、实际发送给 AI 的文本和 API 原始返回会保存在本机。API 原始返回可在设置的数据区域批量清除，也可随单条对话记录删除。")
            }
            Section("发布边界") {
                Text("直接连接模式只适合个人开发。正式发布应使用自有后端代理，长期供应商密钥不得放进 App。")
            }
        }.navigationTitle("隐私说明")
    }
}
