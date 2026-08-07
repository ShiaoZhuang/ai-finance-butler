import Foundation

/// 本地模型运行生命周期：延迟 load、单路串行生成、取消、unload。
/// 第一版同时只允许一个生成任务；切换模型、删除模型或热状态变化时先取消再卸载。
actor LocalRuntimeCoordinator {
    enum RuntimeState: Sendable, Equatable {
        case idle
        case loading(LocalModelManifest)
        case loaded(LocalModelManifest)
        case generating(LocalModelManifest)
    }

    private let engine: any LocalInferenceEngine
    private let store: LocalModelStore
    private var currentManifest: LocalModelManifest?
    private var generationTask: GenerationTaskBox?

    /// 用 class box 提供任务身份，供 defer 中安全清除当前句柄。
    private final class GenerationTaskBox {
        let task: Task<LocalGenerationResult, Error>

        init(task: Task<LocalGenerationResult, Error>) {
            self.task = task
        }
    }

    /// 当前 engine 的执行路径（供 trace 使用；不依赖 actor 隔离）。
    nonisolated let executionPath: ExecutionPath

    init(
        engine: any LocalInferenceEngine = LocalInferenceEngineFactory.make(),
        store: LocalModelStore
    ) {
        self.engine = engine
        self.store = store
        executionPath = engine.executionPath
    }

    var state: RuntimeState {
        if let currentManifest {
            if generationTask != nil { return .generating(currentManifest) }
            return .loaded(currentManifest)
        }
        return .idle
    }

    /// 加载指定模型（幂等）。仅在切换模型时先取消并卸载旧模型。
    func ensureLoaded(manifest: LocalModelManifest) async throws {
        if let current = currentManifest {
            if current.id == manifest.id { return }
            generationTask?.task.cancel()
            await engine.unload()
            currentManifest = nil
        }
        guard let installation = try store.installedModel(for: manifest) else {
            throw LocalInferenceError.modelDirectoryMissing(store.installedRoot.path)
        }
        try await engine.load(modelDirectory: installation.directory)
        currentManifest = manifest
    }

    /// 串行生成：后到的请求先等待前一个完成；生成任务通过 `generationTask` 可取消。
    func generate(
        systemPrompt: String,
        userInput: String,
        manifest: LocalModelManifest
    ) async throws -> LocalGenerationResult {
        if let previous = generationTask {
            _ = try? await previous.task.value
        }
        let task = Task { [engine] in
            try await ensureLoaded(manifest: manifest)
            return try await engine.generate(systemPrompt: systemPrompt, userInput: userInput)
        }
        let box = GenerationTaskBox(task: task)
        generationTask = box
        defer {
            if generationTask === box { generationTask = nil }
        }
        do {
            return try await task.value
        } catch {
            if error is CancellationError {
                try Task.checkCancellation()
            }
            throw error
        }
    }

    /// 取消当前生成并卸载模型；删除模型前调用。
    func prepareForDeletion(_ manifest: LocalModelManifest) async {
        guard currentManifest?.id == manifest.id else { return }
        generationTask?.task.cancel()
        _ = await generationTask?.task.result
        await engine.unload()
        currentManifest = nil
    }

    func unload() async {
        generationTask?.task.cancel()
        _ = await generationTask?.task.result
        await engine.unload()
        currentManifest = nil
    }
}
