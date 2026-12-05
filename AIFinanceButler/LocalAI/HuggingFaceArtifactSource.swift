import Foundation

final class HuggingFaceArtifactSource: ModelArtifactSource, @unchecked Sendable {
    private let baseURL: URL
    private let configuration: URLSessionConfiguration

    init(
        baseURL: URL = URL(string: "https://huggingface.co")!,
        configuration: URLSessionConfiguration = .ephemeral
    ) {
        self.baseURL = baseURL
        self.configuration = configuration
    }

    func download(
        file: LocalModelFile,
        manifest: LocalModelManifest,
        to partialFileURL: URL,
        resumeFromByte: Int64,
        progress: @escaping @Sendable (Int64) -> Void
    ) async throws -> ModelArtifactDownloadResult {
        guard manifest.artifactSource == .huggingFace else {
            throw ModelArtifactSourceError.unsupportedSource
        }
        guard resumeFromByte >= 0, resumeFromByte <= file.byteCount else {
            throw ModelArtifactSourceError.invalidResumeOffset(
                expected: file.byteCount,
                actual: resumeFromByte
            )
        }
        let sourceURL = try artifactURL(file: file, manifest: manifest)
        var request = URLRequest(url: sourceURL)
        request.timeoutInterval = 120
        request.setValue("AIFinanceButler/2 LocalModelManager", forHTTPHeaderField: "User-Agent")
        if resumeFromByte > 0 {
            request.setValue("bytes=\(resumeFromByte)-", forHTTPHeaderField: "Range")
        }
        let operation = ArtifactHTTPDownload(
            configuration: configuration,
            request: request,
            destination: partialFileURL,
            resumeOffset: resumeFromByte,
            maximumBytesOnDisk: file.byteCount,
            progress: progress
        )
        let bytesOnDisk = try await operation.run()
        return ModelArtifactDownloadResult(bytesOnDisk: bytesOnDisk, resumedFromByte: resumeFromByte)
    }

    func artifactURL(file: LocalModelFile, manifest: LocalModelManifest) throws -> URL {
        guard baseURL.scheme == "https", baseURL.host != nil else {
            throw ModelArtifactSourceError.invalidBaseURL
        }
        try manifest.validate()
        var url = baseURL
        for component in manifest.upstreamModelID.split(separator: "/") {
            url.appendPathComponent(String(component), isDirectory: true)
        }
        url.appendPathComponent("resolve", isDirectory: true)
        url.appendPathComponent(manifest.revisionSHA, isDirectory: true)
        for component in file.relativePath.split(separator: "/") {
            url.appendPathComponent(String(component), isDirectory: false)
        }
        return url
    }
}

private final class ArtifactHTTPDownload: NSObject, URLSessionDataDelegate, @unchecked Sendable {
    private let configuration: URLSessionConfiguration
    private let request: URLRequest
    private let destination: URL
    private let resumeOffset: Int64
    private let maximumBytesOnDisk: Int64
    private let progress: @Sendable (Int64) -> Void
    private let lock = NSLock()

    private var continuation: CheckedContinuation<Int64, Error>?
    private var session: URLSession?
    private var task: URLSessionDataTask?
    private var fileHandle: FileHandle?
    private var bytesOnDisk: Int64
    private var finished = false
    private var responseAccepted = false
    private var lastReportedBytes: Int64

    init(
        configuration: URLSessionConfiguration,
        request: URLRequest,
        destination: URL,
        resumeOffset: Int64,
        maximumBytesOnDisk: Int64,
        progress: @escaping @Sendable (Int64) -> Void
    ) {
        self.configuration = configuration
        self.request = request
        self.destination = destination
        self.resumeOffset = resumeOffset
        self.maximumBytesOnDisk = maximumBytesOnDisk
        self.progress = progress
        bytesOnDisk = resumeOffset
        lastReportedBytes = resumeOffset
    }

    func run() async throws -> Int64 {
        try prepareDestination()
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                lock.lock()
                self.continuation = continuation
                let queue = OperationQueue()
                queue.maxConcurrentOperationCount = 1
                let session = URLSession(configuration: configuration, delegate: self, delegateQueue: queue)
                let task = session.dataTask(with: request)
                self.session = session
                self.task = task
                let shouldCancel = Task.isCancelled
                lock.unlock()
                if shouldCancel { task.cancel() }
                else { task.resume() }
            }
        } onCancel: {
            self.cancel()
        }
    }

    func urlSession(
        _ session: URLSession,
        dataTask: URLSessionDataTask,
        didReceive response: URLResponse,
        completionHandler: @escaping (URLSession.ResponseDisposition) -> Void
    ) {
        guard let http = response as? HTTPURLResponse else {
            completionHandler(.cancel)
            finish(.failure(ModelArtifactSourceError.invalidResponse))
            return
        }
        guard 200..<300 ~= http.statusCode else {
            completionHandler(.cancel)
            finish(.failure(ModelArtifactSourceError.rejected(http.statusCode)))
            return
        }
        if resumeOffset > 0 {
            let expectedPrefix = "bytes \(resumeOffset)-"
            guard http.statusCode == 206,
                  http.value(forHTTPHeaderField: "Content-Range")?.hasPrefix(expectedPrefix) == true else {
                completionHandler(.cancel)
                finish(.failure(ModelArtifactSourceError.rangeNotHonored(expectedOffset: resumeOffset)))
                return
            }
        }
        responseAccepted = true
        completionHandler(.allow)
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        guard responseAccepted else { return }
        do {
            guard bytesOnDisk <= maximumBytesOnDisk - Int64(data.count) else {
                dataTask.cancel()
                finish(.failure(ModelArtifactSourceError.responseExceedsDeclaredSize(expected: maximumBytesOnDisk)))
                return
            }
            try fileHandle?.write(contentsOf: data)
            bytesOnDisk += Int64(data.count)
            if bytesOnDisk - lastReportedBytes >= 1_048_576 {
                lastReportedBytes = bytesOnDisk
                progress(bytesOnDisk)
            }
        } catch {
            dataTask.cancel()
            finish(.failure(ModelArtifactSourceError.writeFailed(error.localizedDescription)))
        }
    }

    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest,
        completionHandler: @escaping (URLRequest?) -> Void
    ) {
        guard request.url?.scheme == "https" else {
            completionHandler(nil)
            finish(.failure(ModelArtifactSourceError.insecureRedirect))
            return
        }
        completionHandler(request)
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        if let error {
            if (error as? URLError)?.code == .cancelled {
                finish(.failure(CancellationError()))
            } else {
                finish(.failure(error))
            }
        } else {
            progress(bytesOnDisk)
            finish(.success(bytesOnDisk))
        }
    }

    private func prepareDestination() throws {
        let fileManager = FileManager.default
        try fileManager.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
        if !fileManager.fileExists(atPath: destination.path) {
            _ = fileManager.createFile(atPath: destination.path, contents: nil)
        }
        let actualSize = Int64(try destination.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? -1)
        guard actualSize == resumeOffset else {
            throw ModelArtifactSourceError.invalidResumeOffset(expected: resumeOffset, actual: actualSize)
        }
        let handle = try FileHandle(forWritingTo: destination)
        try handle.seekToEnd()
        fileHandle = handle
    }

    private func cancel() {
        lock.lock()
        let task = task
        lock.unlock()
        task?.cancel()
    }

    private func finish(_ result: Result<Int64, Error>) {
        lock.lock()
        guard !finished else {
            lock.unlock()
            return
        }
        finished = true
        let continuation = continuation
        self.continuation = nil
        let session = session
        self.session = nil
        task = nil
        let fileHandle = fileHandle
        self.fileHandle = nil
        lock.unlock()

        try? fileHandle?.close()
        session?.finishTasksAndInvalidate()
        continuation?.resume(with: result)
    }
}
