import Foundation

enum LocalModelArtifactSourceKind: String, Codable, Sendable, Equatable {
    case huggingFace
    case backgroundAssets
}

enum LocalModelCapability: String, Codable, Sendable, Equatable {
    case textGeneration
    case structuredLedgerExtraction
}

struct LocalModelFile: Codable, Sendable, Equatable {
    let relativePath: String
    let byteCount: Int64
    let sha256: String
}

struct LocalModelManifest: Codable, Sendable, Equatable, Identifiable {
    let id: String
    let displayName: String
    let upstreamModelID: String
    let artifactSource: LocalModelArtifactSourceKind
    let revisionSHA: String
    let quantization: String
    let license: String
    let expectedDownloadBytes: Int64
    let expectedInstalledBytes: Int64
    let minimumOS: String
    let supportedLanguages: [String]
    let capabilities: [LocalModelCapability]
    let files: [LocalModelFile]
    let promptTemplateVersion: String
    let schemaVersion: String

    func validate() throws {
        try LocalModelPathValidator.validateIdentifier(id, field: "model id")
        guard !displayName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw LocalModelManifestError.emptyField("displayName")
        }
        let upstreamParts = upstreamModelID.split(separator: "/", omittingEmptySubsequences: false)
        guard upstreamParts.count == 2 else { throw LocalModelManifestError.invalidUpstreamModelID }
        try upstreamParts.forEach {
            try LocalModelPathValidator.validateIdentifier(String($0), field: "upstream model id")
        }
        try LocalModelPathValidator.validateRevision(revisionSHA)
        guard expectedDownloadBytes > 0, expectedInstalledBytes >= expectedDownloadBytes else {
            throw LocalModelManifestError.invalidExpectedBytes
        }
        guard !minimumOS.isEmpty, !supportedLanguages.isEmpty, !capabilities.isEmpty else {
            throw LocalModelManifestError.incompleteMetadata
        }
        guard !promptTemplateVersion.isEmpty, !schemaVersion.isEmpty, !files.isEmpty else {
            throw LocalModelManifestError.incompleteMetadata
        }
        var seenPaths = Set<String>()
        var fileBytes: Int64 = 0
        for file in files {
            try LocalModelPathValidator.validateRelativePath(file.relativePath)
            guard file.relativePath != LocalModelStore.checkpointFilename,
                  file.relativePath != LocalModelStore.installedMarkerFilename else {
                throw LocalModelManifestError.reservedFile(file.relativePath)
            }
            guard seenPaths.insert(file.relativePath).inserted else {
                throw LocalModelManifestError.duplicateFile(file.relativePath)
            }
            guard file.byteCount > 0 else { throw LocalModelManifestError.invalidFileSize(file.relativePath) }
            guard file.sha256.range(of: #"^[0-9a-f]{64}$"#, options: .regularExpression) != nil else {
                throw LocalModelManifestError.invalidSHA256(file.relativePath)
            }
            let (sum, overflow) = fileBytes.addingReportingOverflow(file.byteCount)
            guard !overflow else { throw LocalModelManifestError.invalidExpectedBytes }
            fileBytes = sum
        }
        for path in seenPaths where seenPaths.contains(path + ".partial") {
            throw LocalModelManifestError.conflictingPartialFile(path)
        }
        guard fileBytes == expectedDownloadBytes else {
            throw LocalModelManifestError.fileSizeTotalMismatch(expected: expectedDownloadBytes, actual: fileBytes)
        }
    }
}

enum LocalModelManifestError: LocalizedError, Equatable {
    case emptyField(String)
    case invalidUpstreamModelID
    case invalidExpectedBytes
    case incompleteMetadata
    case duplicateFile(String)
    case invalidFileSize(String)
    case invalidSHA256(String)
    case reservedFile(String)
    case conflictingPartialFile(String)
    case fileSizeTotalMismatch(expected: Int64, actual: Int64)

    var errorDescription: String? {
        switch self {
        case .emptyField(let field): "模型 manifest 缺少 \(field)"
        case .invalidUpstreamModelID: "模型上游 ID 必须是 namespace/name"
        case .invalidExpectedBytes: "模型 manifest 的预期大小无效"
        case .incompleteMetadata: "模型 manifest 元数据不完整"
        case .duplicateFile(let path): "模型 manifest 包含重复文件：\(path)"
        case .invalidFileSize(let path): "模型文件大小无效：\(path)"
        case .invalidSHA256(let path): "模型文件 SHA-256 无效：\(path)"
        case .reservedFile(let path): "模型 manifest 使用了保留文件名：\(path)"
        case .conflictingPartialFile(let path): "模型文件与下载暂存文件冲突：\(path)"
        case .fileSizeTotalMismatch(let expected, let actual):
            "模型文件大小合计不匹配（预期 \(expected)，实际 \(actual)）"
        }
    }
}

enum LocalModelPathError: LocalizedError, Equatable {
    case invalidIdentifier(field: String, value: String)
    case invalidRevision(String)
    case unsafeRelativePath(String)

    var errorDescription: String? {
        switch self {
        case .invalidIdentifier(let field, let value): "无效的 \(field)：\(value)"
        case .invalidRevision(let value): "无效的固定 revision：\(value)"
        case .unsafeRelativePath(let value): "拒绝不安全的模型相对路径：\(value)"
        }
    }
}

enum LocalModelPathValidator {
    static func validateIdentifier(_ value: String, field: String) throws {
        guard value.range(of: #"^[A-Za-z0-9][A-Za-z0-9._-]{0,127}$"#, options: .regularExpression) != nil,
              value != ".", value != ".." else {
            throw LocalModelPathError.invalidIdentifier(field: field, value: value)
        }
    }

    static func validateRevision(_ value: String) throws {
        guard value.range(of: #"^[0-9a-f]{40}$"#, options: .regularExpression) != nil else {
            throw LocalModelPathError.invalidRevision(value)
        }
    }

    static func validateRelativePath(_ value: String) throws {
        guard !value.isEmpty,
              !value.hasPrefix("/"),
              !value.hasPrefix("~"),
              !value.contains("\\"),
              !value.contains("\0") else {
            throw LocalModelPathError.unsafeRelativePath(value)
        }
        let components = value.split(separator: "/", omittingEmptySubsequences: false)
        guard !components.isEmpty,
              components.allSatisfy({ !$0.isEmpty && $0 != "." && $0 != ".." }) else {
            throw LocalModelPathError.unsafeRelativePath(value)
        }
    }
}
