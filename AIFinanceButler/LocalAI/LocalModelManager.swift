import Foundation

struct LocalModelDownloadProgress: Sendable, Equatable {
    let downloadedBytes: Int64
    let totalBytes: Int64

    var fractionCompleted: Double {
        guard totalBytes > 0 else { return 0 }
        return min(1, max(0, Double(downloadedBytes) / Double(totalBytes)))
    }
}

struct LocalModelFailure: Sendable, Equatable {
    let message: String
    let recoverable: Bool
}

enum LocalModelState: Sendable, Equatable {
    case notInstalled
    case queued
    case downloading(LocalModelDownloadProgress)
    case paused(LocalModelDownloadCheckpoint)
    case verifying
    case installing
    case ready(LocalModelInstallation)
    case loading(LocalModelInstallation)
    case loaded(LocalModelInstallation)
    case updateAvailable(LocalModelInstallation)
    case deleting
    case failed(LocalModelFailure)
}

actor LocalModelManager {
    static let installationSafetyMarginBytes: Int64 = 536_870_912

    private enum CancellationIntent: Equatable {
        case pause
        case cancel
    }

    private let catalog: LocalModelCatalog
    private let store: LocalModelStore
    private let artifactSource: any ModelArtifactSource
    private let capacityProvider: @Sendable () -> Int64?
    private let prepareForDeletion: @Sendable (LocalModelManifest) async -> Void

    private var states: [String: LocalModelState] = [:]
    private var activeTasks: [String: Task<Void, Never>] = [:]
    private var cancellationIntents: [String: CancellationIntent] = [:]
    private var continuations: [String: [UUID: AsyncStream<LocalModelState>.Continuation]] = [:]

    init(
        catalog: LocalModelCatalog = .production,
        store: LocalModelStore,
        artifactSource: any ModelArtifactSource = HuggingFaceArtifactSource(),
        capacityProvider: (@Sendable () -> Int64?)? = nil,
        prepareForDeletion: @escaping @Sendable (LocalModelManifest) async -> Void = { _ in }
    ) {
        self.catalog = catalog
        self.store = store
        self.artifactSource = artifactSource
        self.capacityProvider = capacityProvider ?? { store.availableCapacityForImportantUsage() }
        self.prepareForDeletion = prepareForDeletion
    }

    func currentState(for modelID: String) -> LocalModelState {
        states[modelID] ?? .notInstalled
    }

    func stateUpdates(for modelID: String) -> AsyncStream<LocalModelState> {
        let id = UUID()
        var capturedContinuation: AsyncStream<LocalModelState>.Continuation?
        let stream = AsyncStream<LocalModelState> { continuation in
            capturedContinuation = continuation
        }
        guard let continuation = capturedContinuation else { return stream }
        continuations[modelID, default: [:]][id] = continuation
        continuation.yield(currentState(for: modelID))
        continuation.onTermination = { [weak self] _ in
            Task { await self?.removeContinuation(id, for: modelID) }
        }
        return stream
    }

    @discardableResult
    func refresh(modelID: String) -> LocalModelState {
        do {
            let manifest = try catalog.manifest(id: modelID)
            if let installation = try store.installedModel(for: manifest) {
                setState(.ready(installation), for: modelID)
            } else {
                let downloaded = try store.downloadedBytes(for: manifest)
                if downloaded > 0 {
                    let checkpoint = LocalModelDownloadCheckpoint(
                        modelID: manifest.id,
                        revisionSHA: manifest.revisionSHA,
                        downloadedBytes: downloaded,
                        updatedAt: .now
                    )
                    try store.writeCheckpoint(checkpoint, for: manifest)
                    setState(.paused(checkpoint), for: modelID)
                } else {
                    setState(.notInstalled, for: modelID)
                }
            }
        } catch {
            setState(.failed(.init(message: error.localizedDescription, recoverable: true)), for: modelID)
        }
        return currentState(for: modelID)
    }

    func startDownload(modelID: String) {
        guard activeTasks[modelID] == nil else { return }
        do {
            let manifest = try catalog.manifest(id: modelID)
            switch currentState(for: modelID) {
            case .ready, .loading, .loaded, .updateAvailable:
                return
            default:
                break
            }
            cancellationIntents[modelID] = nil
            setState(.queued, for: modelID)
            let task = Task { [weak self] in
                guard let self else { return }
                await self.performDownload(manifest)
            }
            activeTasks[modelID] = task
        } catch {
            setState(.failed(.init(message: error.localizedDescription, recoverable: false)), for: modelID)
        }
    }

    func pauseDownload(modelID: String) async {
        guard let task = activeTasks[modelID] else { return }
        cancellationIntents[modelID] = .pause
        task.cancel()
        await task.value
    }

    func resumeDownload(modelID: String) {
        switch currentState(for: modelID) {
        case .paused:
            startDownload(modelID: modelID)
        case .failed(let failure) where failure.recoverable:
            startDownload(modelID: modelID)
        default:
            break
        }
    }

    func cancelDownload(modelID: String) async {
        if let task = activeTasks[modelID] {
            cancellationIntents[modelID] = .cancel
            task.cancel()
            await task.value
            return
        }
        switch currentState(for: modelID) {
        case .ready, .loading, .loaded, .updateAvailable, .deleting:
            return
        default:
            break
        }
        do {
            let manifest = try catalog.manifest(id: modelID)
            try store.removeStaging(for: manifest)
            setState(.notInstalled, for: modelID)
        } catch {
            setState(.failed(.init(message: error.localizedDescription, recoverable: true)), for: modelID)
        }
    }

    func deleteModel(modelID: String) async {
        if let task = activeTasks[modelID] {
            cancellationIntents[modelID] = .cancel
            task.cancel()
            await task.value
        }
        do {
            let manifest = try catalog.manifest(id: modelID)
            setState(.deleting, for: modelID)
            await prepareForDeletion(manifest)
            try store.removeInstallation(for: manifest)
            try store.removeStaging(for: manifest)
            setState(.notInstalled, for: modelID)
        } catch {
            setState(.failed(.init(message: error.localizedDescription, recoverable: true)), for: modelID)
        }
    }

    func waitForCurrentOperation(modelID: String) async {
        let task = activeTasks[modelID]
        await task?.value
    }

    func markLoading(modelID: String) {
        if case .ready(let installation) = currentState(for: modelID) {
            setState(.loading(installation), for: modelID)
        }
    }

    func markLoaded(modelID: String) {
        if case .loading(let installation) = currentState(for: modelID) {
            setState(.loaded(installation), for: modelID)
        }
    }

    func markUnloaded(modelID: String) {
        switch currentState(for: modelID) {
        case .loading(let installation), .loaded(let installation), .updateAvailable(let installation):
            setState(.ready(installation), for: modelID)
        default:
            break
        }
    }

    private func performDownload(_ manifest: LocalModelManifest) async {
        defer {
            activeTasks[manifest.id] = nil
            cancellationIntents[manifest.id] = nil
        }
        do {
            let stagingDirectory = try store.prepareStaging(for: manifest)
            let alreadyDownloaded = try store.downloadedBytes(for: manifest)
            try ensureCapacity(for: manifest, alreadyDownloadedBytes: alreadyDownloaded)
            setState(
                .downloading(.init(downloadedBytes: alreadyDownloaded, totalBytes: manifest.expectedDownloadBytes)),
                for: manifest.id
            )

            var completedBeforeCurrentFile: Int64 = 0
            for file in manifest.files {
                try Task.checkCancellation()
                let completedURL = try store.artifactURL(relativePath: file.relativePath, in: stagingDirectory)
                if let completedSize = try store.regularFileSizeIfPresent(at: completedURL) {
                    if completedSize == file.byteCount {
                        completedBeforeCurrentFile += completedSize
                        continue
                    }
                    try store.removeFileIfPresent(at: completedURL)
                }

                let partialURL = try store.partialArtifactURL(for: file, in: stagingDirectory)
                var resumeOffset = try store.regularFileSizeIfPresent(at: partialURL) ?? 0
                if resumeOffset > file.byteCount {
                    try store.removeFileIfPresent(at: partialURL)
                    resumeOffset = 0
                }
                let baseBytes = completedBeforeCurrentFile
                let manager = self
                let result = try await artifactSource.download(
                    file: file,
                    manifest: manifest,
                    to: partialURL,
                    resumeFromByte: resumeOffset
                ) { downloadedForFile in
                    Task {
                        await manager.recordProgress(
                            modelID: manifest.id,
                            downloadedBytes: baseBytes + downloadedForFile,
                            totalBytes: manifest.expectedDownloadBytes
                        )
                    }
                }
                guard result.bytesOnDisk == file.byteCount else {
                    throw LocalModelStoreError.invalidFileSize(
                        path: file.relativePath,
                        expected: file.byteCount,
                        actual: result.bytesOnDisk
                    )
                }
                try store.promotePartialFile(from: partialURL, to: completedURL)
                completedBeforeCurrentFile += file.byteCount
                try persistCheckpoint(for: manifest)
            }

            setState(.verifying, for: manifest.id)
            do {
                let verification = Task.detached(priority: .utility) { [store] in
                    try store.verifyFiles(for: manifest, in: stagingDirectory)
                }
                try await withTaskCancellationHandler {
                    try await verification.value
                } onCancel: {
                    verification.cancel()
                }
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                try? store.removeStaging(for: manifest)
                throw error
            }
            try Task.checkCancellation()
            setState(.installing, for: manifest.id)
            let installation = try store.install(manifest, from: stagingDirectory)
            setState(.ready(installation), for: manifest.id)
        } catch is CancellationError {
            handleCancellation(for: manifest)
        } catch {
            setState(
                .failed(.init(message: error.localizedDescription, recoverable: isRecoverable(error))),
                for: manifest.id
            )
        }
    }

    private func ensureCapacity(for manifest: LocalModelManifest, alreadyDownloadedBytes: Int64) throws {
        guard let available = capacityProvider() else { return }
        let remainingDownload = max(0, manifest.expectedDownloadBytes - alreadyDownloadedBytes)
        let (downloadAndInstall, firstOverflow) = remainingDownload.addingReportingOverflow(
            manifest.expectedInstalledBytes
        )
        let (required, secondOverflow) = downloadAndInstall.addingReportingOverflow(
            Self.installationSafetyMarginBytes
        )
        guard !firstOverflow, !secondOverflow else {
            throw LocalModelManagerError.invalidCapacityCalculation
        }
        guard available >= required else {
            throw LocalModelManagerError.insufficientStorage(required: required, available: available)
        }
    }

    private func handleCancellation(for manifest: LocalModelManifest) {
        do {
            if cancellationIntents[manifest.id] == .cancel {
                try store.removeStaging(for: manifest)
                setState(.notInstalled, for: manifest.id)
            } else {
                let checkpoint = try persistCheckpoint(for: manifest)
                setState(.paused(checkpoint), for: manifest.id)
            }
        } catch {
            setState(.failed(.init(message: error.localizedDescription, recoverable: true)), for: manifest.id)
        }
    }

    @discardableResult
    private func persistCheckpoint(for manifest: LocalModelManifest) throws -> LocalModelDownloadCheckpoint {
        let checkpoint = LocalModelDownloadCheckpoint(
            modelID: manifest.id,
            revisionSHA: manifest.revisionSHA,
            downloadedBytes: try store.downloadedBytes(for: manifest),
            updatedAt: .now
        )
        try store.writeCheckpoint(checkpoint, for: manifest)
        return checkpoint
    }

    private func recordProgress(modelID: String, downloadedBytes: Int64, totalBytes: Int64) {
        guard activeTasks[modelID] != nil,
              case .downloading(let currentProgress) = currentState(for: modelID),
              downloadedBytes >= currentProgress.downloadedBytes else { return }
        setState(
            .downloading(.init(downloadedBytes: min(totalBytes, downloadedBytes), totalBytes: totalBytes)),
            for: modelID
        )
    }

    private func isRecoverable(_ error: Error) -> Bool {
        if let managerError = error as? LocalModelManagerError {
            switch managerError {
            case .insufficientStorage: return true
            case .invalidCapacityCalculation: return false
            }
        }
        if error is LocalModelPathError || error is LocalModelManifestError { return false }
        return true
    }

    private func setState(_ state: LocalModelState, for modelID: String) {
        states[modelID] = state
        continuations[modelID]?.values.forEach { $0.yield(state) }
    }

    private func removeContinuation(_ id: UUID, for modelID: String) {
        continuations[modelID]?[id] = nil
        if continuations[modelID]?.isEmpty == true { continuations[modelID] = nil }
    }
}

enum LocalModelManagerError: LocalizedError, Equatable {
    case insufficientStorage(required: Int64, available: Int64)
    case invalidCapacityCalculation

    var errorDescription: String? {
        switch self {
        case .insufficientStorage(let required, let available):
            "存储空间不足：至少需要 \(required) bytes，当前可用 \(available) bytes"
        case .invalidCapacityCalculation:
            "模型 manifest 的容量计算溢出"
        }
    }
}
