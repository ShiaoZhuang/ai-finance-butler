import Foundation

struct ModelArtifactDownloadResult: Sendable, Equatable {
    let bytesOnDisk: Int64
    let resumedFromByte: Int64
}

protocol ModelArtifactSource: Sendable {
    func download(
        file: LocalModelFile,
        manifest: LocalModelManifest,
        to partialFileURL: URL,
        resumeFromByte: Int64,
        progress: @escaping @Sendable (Int64) -> Void
    ) async throws -> ModelArtifactDownloadResult
}

enum ModelArtifactSourceError: LocalizedError, Equatable {
    case unsupportedSource
    case invalidBaseURL
    case invalidResumeOffset(expected: Int64, actual: Int64)
    case rejected(Int)
    case invalidResponse
    case rangeNotHonored(expectedOffset: Int64)
    case responseExceedsDeclaredSize(expected: Int64)
    case insecureRedirect
    case writeFailed(String)

    var errorDescription: String? {
        switch self {
        case .unsupportedSource: "模型 manifest 的下载来源不受支持"
        case .invalidBaseURL: "模型下载地址无效"
        case .invalidResumeOffset(let expected, let actual):
            "模型断点位置不一致（预期 \(expected)，实际 \(actual)）"
        case .rejected(let statusCode): "模型文件下载失败（HTTP \(statusCode)）"
        case .invalidResponse: "模型下载服务返回了无效响应"
        case .rangeNotHonored(let offset): "模型下载服务未接受从第 \(offset) 字节继续"
        case .responseExceedsDeclaredSize(let expected):
            "模型下载响应超过 manifest 声明的 \(expected) bytes"
        case .insecureRedirect: "模型下载服务尝试跳转到非 HTTPS 地址"
        case .writeFailed(let message): "写入模型暂存文件失败：\(message)"
        }
    }
}
