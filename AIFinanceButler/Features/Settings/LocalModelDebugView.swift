import SwiftUI

#if DEBUG
struct LocalModelDebugView: View {
    @Environment(AppEnvironment.self) private var environment
    @State private var state: LocalModelState = .notInstalled
    @State private var showDeleteConfirmation = false

    private let manifest = LocalModelManifest.qwen35TwoBMLX4Bit

    var body: some View {
        Form {
            Section("固定模型") {
                LabeledContent("名称", value: manifest.displayName)
                LabeledContent("量化", value: manifest.quantization)
                LabeledContent("下载大小", value: formattedBytes(manifest.expectedDownloadBytes))
                LabeledContent("License", value: manifest.license)
                LabeledContent("Revision", value: String(manifest.revisionSHA.prefix(12)))
            }

            Section("状态") {
                stateContent
                actionContent
            }

            Section {
                Text("Debug 下载器只接受 catalog 中固定 revision 和 SHA-256。全部文件校验通过后才会原子移动到 Application Support；模型不会进入 App 包或 iCloud 备份。")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
        .navigationTitle("本地模型 Debug")
        .task { await observeState() }
        .confirmationDialog(
            "删除本地模型？",
            isPresented: $showDeleteConfirmation,
            titleVisibility: .visible
        ) {
            Button("删除模型", role: .destructive) {
                Task { await environment.localModelManager.deleteModel(modelID: manifest.id) }
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text("只删除 \(manifest.id) 的当前固定 revision，不影响账本或其他模型。")
        }
    }

    @ViewBuilder
    private var stateContent: some View {
        switch state {
        case .notInstalled:
            Label("未安装", systemImage: "arrow.down.circle")
        case .queued:
            HStack {
                Label("等待下载", systemImage: "clock")
                Spacer()
                ProgressView()
            }
        case .downloading(let progress):
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Label("下载中", systemImage: "arrow.down.circle.fill")
                    Spacer()
                    Text(progress.fractionCompleted, format: .percent.precision(.fractionLength(1)))
                        .monospacedDigit()
                }
                ProgressView(value: progress.fractionCompleted)
                Text("\(formattedBytes(progress.downloadedBytes)) / \(formattedBytes(progress.totalBytes))")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        case .paused(let checkpoint):
            Label(
                "已暂停 · \(formattedBytes(checkpoint.downloadedBytes))",
                systemImage: "pause.circle"
            )
        case .verifying:
            progressLabel("正在校验 SHA-256", systemImage: "checkmark.shield")
        case .installing:
            progressLabel("正在原子安装", systemImage: "internaldrive")
        case .ready(let installation):
            installationLabel("已就绪", installation: installation, systemImage: "checkmark.circle.fill")
        case .loading(let installation):
            installationLabel("正在加载", installation: installation, systemImage: "bolt.circle")
        case .loaded(let installation):
            installationLabel("已加载", installation: installation, systemImage: "bolt.circle.fill")
        case .updateAvailable(let installation):
            installationLabel("有可用更新", installation: installation, systemImage: "arrow.triangle.2.circlepath")
        case .deleting:
            progressLabel("正在删除", systemImage: "trash")
        case .failed(let failure):
            VStack(alignment: .leading, spacing: 6) {
                Label(failure.recoverable ? "操作失败，可重试" : "操作失败", systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(.red)
                Text(failure.message)
                    .font(.caption)
                    .textSelection(.enabled)
            }
        }
    }

    @ViewBuilder
    private var actionContent: some View {
        switch state {
        case .notInstalled:
            Button("下载模型（约 \(formattedBytes(manifest.expectedDownloadBytes))）") {
                Task { await environment.localModelManager.startDownload(modelID: manifest.id) }
            }
        case .queued, .downloading:
            Button("暂停下载") {
                Task { await environment.localModelManager.pauseDownload(modelID: manifest.id) }
            }
            Button("取消并清除暂存", role: .destructive) {
                Task { await environment.localModelManager.cancelDownload(modelID: manifest.id) }
            }
        case .paused:
            Button("继续下载") {
                Task { await environment.localModelManager.resumeDownload(modelID: manifest.id) }
            }
            Button("取消并清除暂存", role: .destructive) {
                Task { await environment.localModelManager.cancelDownload(modelID: manifest.id) }
            }
        case .verifying:
            Button("取消") {
                Task { await environment.localModelManager.cancelDownload(modelID: manifest.id) }
            }
        case .installing:
            Text("原子安装完成前不可中断")
                .font(.footnote)
                .foregroundStyle(.secondary)
        case .ready, .loading, .loaded, .updateAvailable:
            Button("删除模型", role: .destructive) {
                showDeleteConfirmation = true
            }
        case .failed(let failure):
            if failure.recoverable {
                Button("重试") {
                    Task { await environment.localModelManager.resumeDownload(modelID: manifest.id) }
                }
            }
            Button("清除暂存", role: .destructive) {
                Task { await environment.localModelManager.cancelDownload(modelID: manifest.id) }
            }
        case .deleting:
            EmptyView()
        }
    }

    private func observeState() async {
        let updates = await environment.localModelManager.stateUpdates(for: manifest.id)
        _ = await environment.localModelManager.refresh(modelID: manifest.id)
        for await update in updates {
            guard !Task.isCancelled else { break }
            state = update
        }
    }

    private func formattedBytes(_ bytes: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }

    private func progressLabel(_ text: String, systemImage: String) -> some View {
        HStack {
            Label(text, systemImage: systemImage)
            Spacer()
            ProgressView()
        }
    }

    private func installationLabel(
        _ text: String,
        installation: LocalModelInstallation,
        systemImage: String
    ) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Label(text, systemImage: systemImage)
                .foregroundStyle(.green)
            Text("实际占用 \(formattedBytes(installation.allocatedBytes))")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }
}
#endif
