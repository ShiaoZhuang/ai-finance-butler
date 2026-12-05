import CryptoKit
import Foundation

struct LocalModelStorageUsage: Sendable, Equatable {
    let logicalBytes: Int64
    let allocatedBytes: Int64
}

struct LocalModelInstallation: Codable, Sendable, Equatable {
    let modelID: String
    let revisionSHA: String
    let directory: URL
    let logicalBytes: Int64
    let allocatedBytes: Int64
    let installedAt: Date
}

struct LocalModelDownloadCheckpoint: Codable, Sendable, Equatable {
    let modelID: String
    let revisionSHA: String
    let downloadedBytes: Int64
    let updatedAt: Date
}

enum LocalModelStoreError: LocalizedError, Equatable {
    case pathEscapedRoot(String)
    case symbolicLink(String)
    case missingFile(String)
    case invalidFileSize(path: String, expected: Int64, actual: Int64)
    case checksumMismatch(path: String, expected: String, actual: String)
    case unexpectedFile(String)
    case invalidInstalledMarker
    case destinationAlreadyExists(String)
    case differentVolume

    var errorDescription: String? {
        switch self {
        case .pathEscapedRoot(let path): "模型路径越过受控目录：\(path)"
        case .symbolicLink(let path): "模型目录中禁止符号链接：\(path)"
        case .missingFile(let path): "模型文件缺失：\(path)"
        case .invalidFileSize(let path, let expected, let actual):
            "模型文件大小错误：\(path)（预期 \(expected)，实际 \(actual)）"
        case .checksumMismatch(let path, _, _): "模型文件校验失败：\(path)"
        case .unexpectedFile(let path): "模型目录包含未声明文件：\(path)"
        case .invalidInstalledMarker: "本地模型安装标记无效"
        case .destinationAlreadyExists(let path): "模型安装目标已存在：\(path)"
        case .differentVolume: "下载暂存区与模型安装目录不在同一磁盘卷，无法原子安装"
        }
    }
}

struct LocalModelStore: @unchecked Sendable {
    static let checkpointFilename = ".download-checkpoint.json"
    static let installedMarkerFilename = ".installed-model.json"

    let installedRoot: URL
    let stagingRoot: URL
    private let fileManager: FileManager

    init(
        fileManager: FileManager = .default,
        installedRoot: URL? = nil,
        stagingRoot: URL? = nil
    ) throws {
        self.fileManager = fileManager
        if let installedRoot, let stagingRoot {
            self.installedRoot = installedRoot.standardizedFileURL
            self.stagingRoot = stagingRoot.standardizedFileURL
        } else {
            let applicationSupport = try fileManager.url(
                for: .applicationSupportDirectory,
                in: .userDomainMask,
                appropriateFor: nil,
                create: true
            )
            let caches = try fileManager.url(
                for: .cachesDirectory,
                in: .userDomainMask,
                appropriateFor: nil,
                create: true
            )
            self.installedRoot = applicationSupport.appendingPathComponent("LocalModels", isDirectory: true)
            self.stagingRoot = caches.appendingPathComponent("ModelStaging", isDirectory: true)
        }
        try prepareRoots()
    }

    func stagingDirectory(for manifest: LocalModelManifest) throws -> URL {
        try manifest.validate()
        return try childDirectory(root: stagingRoot, components: [manifest.id, manifest.revisionSHA])
    }

    func installationDirectory(for manifest: LocalModelManifest) throws -> URL {
        try manifest.validate()
        return try childDirectory(root: installedRoot, components: [manifest.id, manifest.revisionSHA])
    }

    func artifactURL(relativePath: String, in directory: URL) throws -> URL {
        try LocalModelPathValidator.validateRelativePath(relativePath)
        var result = directory.standardizedFileURL
        try rejectSymbolicLinkIfPresent(at: result)
        for component in relativePath.split(separator: "/") {
            result.appendPathComponent(String(component), isDirectory: false)
            try rejectSymbolicLinkIfPresent(at: result)
        }
        result = result.standardizedFileURL
        guard isDescendant(result, of: directory) else {
            throw LocalModelStoreError.pathEscapedRoot(relativePath)
        }
        return result
    }

    func partialArtifactURL(for file: LocalModelFile, in stagingDirectory: URL) throws -> URL {
        try artifactURL(relativePath: file.relativePath + ".partial", in: stagingDirectory)
    }

    func prepareStaging(for manifest: LocalModelManifest) throws -> URL {
        let directory = try stagingDirectory(for: manifest)
        try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
        for file in manifest.files {
            let parent = try artifactURL(relativePath: file.relativePath, in: directory).deletingLastPathComponent()
            try fileManager.createDirectory(at: parent, withIntermediateDirectories: true)
        }
        return directory
    }

    func writeCheckpoint(_ checkpoint: LocalModelDownloadCheckpoint, for manifest: LocalModelManifest) throws {
        let directory = try prepareStaging(for: manifest)
        let data = try JSONEncoder.localModelEncoder.encode(checkpoint)
        try data.write(
            to: directory.appendingPathComponent(Self.checkpointFilename),
            options: [.atomic, .completeFileProtectionUnlessOpen]
        )
    }

    func checkpoint(for manifest: LocalModelManifest) throws -> LocalModelDownloadCheckpoint? {
        let url = try stagingDirectory(for: manifest).appendingPathComponent(Self.checkpointFilename)
        guard fileManager.fileExists(atPath: url.path) else { return nil }
        let checkpoint = try JSONDecoder.localModelDecoder.decode(
            LocalModelDownloadCheckpoint.self,
            from: Data(contentsOf: url)
        )
        guard checkpoint.modelID == manifest.id, checkpoint.revisionSHA == manifest.revisionSHA else {
            throw LocalModelStoreError.invalidInstalledMarker
        }
        return checkpoint
    }

    func downloadedBytes(for manifest: LocalModelManifest) throws -> Int64 {
        let directory = try stagingDirectory(for: manifest)
        guard fileManager.fileExists(atPath: directory.path) else { return 0 }
        return try manifest.files.reduce(into: Int64(0)) { total, file in
            let completed = try artifactURL(relativePath: file.relativePath, in: directory)
            let partial = try partialArtifactURL(for: file, in: directory)
            if let completedSize = try regularFileSizeIfPresent(at: completed) {
                total += min(file.byteCount, completedSize)
            } else if let partialSize = try regularFileSizeIfPresent(at: partial) {
                total += min(file.byteCount, partialSize)
            }
        }
    }

    func regularFileSizeIfPresent(at url: URL) throws -> Int64? {
        guard fileManager.fileExists(atPath: url.path) else { return nil }
        let values = try url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey])
        guard values.isSymbolicLink != true else { throw LocalModelStoreError.symbolicLink(url.lastPathComponent) }
        guard values.isRegularFile == true else { throw LocalModelStoreError.missingFile(url.lastPathComponent) }
        return Int64(values.fileSize ?? -1)
    }

    func removeFileIfPresent(at url: URL) throws {
        if fileManager.fileExists(atPath: url.path) { try fileManager.removeItem(at: url) }
    }

    func promotePartialFile(from partialURL: URL, to completedURL: URL) throws {
        guard isDescendant(partialURL, of: stagingRoot), isDescendant(completedURL, of: stagingRoot) else {
            throw LocalModelStoreError.pathEscapedRoot(partialURL.path)
        }
        guard !fileManager.fileExists(atPath: completedURL.path) else {
            throw LocalModelStoreError.destinationAlreadyExists(completedURL.path)
        }
        try fileManager.moveItem(at: partialURL, to: completedURL)
    }

    func verifyFiles(for manifest: LocalModelManifest, in directory: URL) throws {
        let declared = Set(manifest.files.map(\.relativePath))
        for file in manifest.files {
            let url = try artifactURL(relativePath: file.relativePath, in: directory)
            guard let actualSize = try regularFileSizeIfPresent(at: url) else {
                throw LocalModelStoreError.missingFile(file.relativePath)
            }
            guard actualSize == file.byteCount else {
                throw LocalModelStoreError.invalidFileSize(
                    path: file.relativePath,
                    expected: file.byteCount,
                    actual: actualSize
                )
            }
            let actualDigest = try Self.sha256(of: url)
            guard actualDigest == file.sha256 else {
                throw LocalModelStoreError.checksumMismatch(
                    path: file.relativePath,
                    expected: file.sha256,
                    actual: actualDigest
                )
            }
        }

        guard let enumerator = fileManager.enumerator(
            at: directory,
            includingPropertiesForKeys: [.isRegularFileKey, .isSymbolicLinkKey],
            options: []
        ) else { return }
        for case let fileURL as URL in enumerator {
            let values = try fileURL.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
            let relativePath = relativePath(of: fileURL, under: directory)
            if values.isSymbolicLink == true { throw LocalModelStoreError.symbolicLink(relativePath) }
            if values.isRegularFile == true,
               relativePath != Self.checkpointFilename,
               !declared.contains(relativePath) {
                throw LocalModelStoreError.unexpectedFile(relativePath)
            }
        }
    }

    func install(_ manifest: LocalModelManifest, from stagingDirectory: URL, installedAt: Date = .now) throws -> LocalModelInstallation {
        try verifyFiles(for: manifest, in: stagingDirectory)
        let checkpointURL = stagingDirectory.appendingPathComponent(Self.checkpointFilename)
        if fileManager.fileExists(atPath: checkpointURL.path) { try fileManager.removeItem(at: checkpointURL) }

        let destination = try installationDirectory(for: manifest)
        guard !fileManager.fileExists(atPath: destination.path) else {
            throw LocalModelStoreError.destinationAlreadyExists(destination.path)
        }
        try fileManager.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
        guard try sameVolume(stagingDirectory, destination.deletingLastPathComponent()) else {
            throw LocalModelStoreError.differentVolume
        }

        let marker = InstalledMarker(manifest: manifest, installedAt: installedAt)
        let markerData = try JSONEncoder.localModelEncoder.encode(marker)
        try markerData.write(
            to: stagingDirectory.appendingPathComponent(Self.installedMarkerFilename),
            options: [.atomic, .completeFileProtectionUnlessOpen]
        )
        try fileManager.moveItem(at: stagingDirectory, to: destination)
        let usage = try storageUsage(at: destination)
        return LocalModelInstallation(
            modelID: manifest.id,
            revisionSHA: manifest.revisionSHA,
            directory: destination,
            logicalBytes: usage.logicalBytes,
            allocatedBytes: usage.allocatedBytes,
            installedAt: installedAt
        )
    }

    func installedModel(for manifest: LocalModelManifest) throws -> LocalModelInstallation? {
        let directory = try installationDirectory(for: manifest)
        let markerURL = directory.appendingPathComponent(Self.installedMarkerFilename)
        guard fileManager.fileExists(atPath: markerURL.path) else { return nil }
        let marker = try JSONDecoder.localModelDecoder.decode(
            InstalledMarker.self,
            from: Data(contentsOf: markerURL)
        )
        guard marker.manifest == manifest else { throw LocalModelStoreError.invalidInstalledMarker }
        for file in manifest.files {
            let url = try artifactURL(relativePath: file.relativePath, in: directory)
            guard let actual = try regularFileSizeIfPresent(at: url) else {
                throw LocalModelStoreError.missingFile(file.relativePath)
            }
            guard actual == file.byteCount else {
                throw LocalModelStoreError.invalidFileSize(path: file.relativePath, expected: file.byteCount, actual: actual)
            }
        }
        let usage = try storageUsage(at: directory)
        return LocalModelInstallation(
            modelID: manifest.id,
            revisionSHA: manifest.revisionSHA,
            directory: directory,
            logicalBytes: usage.logicalBytes,
            allocatedBytes: usage.allocatedBytes,
            installedAt: marker.installedAt
        )
    }

    func removeInstallation(for manifest: LocalModelManifest) throws {
        let directory = try installationDirectory(for: manifest)
        guard isDescendant(directory, of: installedRoot) else {
            throw LocalModelStoreError.pathEscapedRoot(directory.path)
        }
        if fileManager.fileExists(atPath: directory.path) { try fileManager.removeItem(at: directory) }
    }

    func removeStaging(for manifest: LocalModelManifest) throws {
        let directory = try stagingDirectory(for: manifest)
        guard isDescendant(directory, of: stagingRoot) else {
            throw LocalModelStoreError.pathEscapedRoot(directory.path)
        }
        if fileManager.fileExists(atPath: directory.path) { try fileManager.removeItem(at: directory) }
    }

    func availableCapacityForImportantUsage() -> Int64? {
        (try? installedRoot.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]))?
            .volumeAvailableCapacityForImportantUsage
    }

    func storageUsage(at directory: URL) throws -> LocalModelStorageUsage {
        let keys: Set<URLResourceKey> = [
            .isRegularFileKey,
            .fileSizeKey,
            .fileAllocatedSizeKey,
            .totalFileAllocatedSizeKey
        ]
        guard let enumerator = fileManager.enumerator(
            at: directory,
            includingPropertiesForKeys: Array(keys),
            options: [.skipsHiddenFiles]
        ) else { return LocalModelStorageUsage(logicalBytes: 0, allocatedBytes: 0) }
        var logical: Int64 = 0
        var allocated: Int64 = 0
        for case let fileURL as URL in enumerator {
            let values = try fileURL.resourceValues(forKeys: keys)
            guard values.isRegularFile == true else { continue }
            logical += Int64(values.fileSize ?? 0)
            allocated += Int64(values.totalFileAllocatedSize ?? values.fileAllocatedSize ?? values.fileSize ?? 0)
        }
        return LocalModelStorageUsage(logicalBytes: logical, allocatedBytes: allocated)
    }

    static func sha256(of url: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var hasher = SHA256()
        while let data = try handle.read(upToCount: 1_048_576), !data.isEmpty {
            try Task.checkCancellation()
            hasher.update(data: data)
        }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }

    private func prepareRoots() throws {
        try fileManager.createDirectory(at: installedRoot, withIntermediateDirectories: true)
        try fileManager.createDirectory(at: stagingRoot, withIntermediateDirectories: true)
        var excludedRoot = installedRoot
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try excludedRoot.setResourceValues(values)
    }

    private func childDirectory(root: URL, components: [String]) throws -> URL {
        var result = root.standardizedFileURL
        try rejectSymbolicLinkIfPresent(at: result)
        for component in components {
            if component.count == 40 { try LocalModelPathValidator.validateRevision(component) }
            else { try LocalModelPathValidator.validateIdentifier(component, field: "path component") }
            result.appendPathComponent(component, isDirectory: true)
            try rejectSymbolicLinkIfPresent(at: result)
        }
        guard isDescendant(result, of: root) else { throw LocalModelStoreError.pathEscapedRoot(result.path) }
        return result
    }

    private func isDescendant(_ child: URL, of root: URL) -> Bool {
        let rootComponents = root.standardizedFileURL.pathComponents
        let childComponents = child.standardizedFileURL.pathComponents
        return childComponents.count > rootComponents.count
            && Array(childComponents.prefix(rootComponents.count)) == rootComponents
    }

    private func relativePath(of child: URL, under root: URL) -> String {
        let rootComponents = root.standardizedFileURL.pathComponents
        return child.standardizedFileURL.pathComponents.dropFirst(rootComponents.count).joined(separator: "/")
    }

    private func rejectSymbolicLinkIfPresent(at url: URL) throws {
        if (try? fileManager.destinationOfSymbolicLink(atPath: url.path)) != nil {
            throw LocalModelStoreError.symbolicLink(url.lastPathComponent)
        }
        guard fileManager.fileExists(atPath: url.path) else { return }
        let attributes = try fileManager.attributesOfItem(atPath: url.path)
        if attributes[.type] as? FileAttributeType == .typeSymbolicLink {
            throw LocalModelStoreError.symbolicLink(url.lastPathComponent)
        }
    }

    private func sameVolume(_ lhs: URL, _ rhs: URL) throws -> Bool {
        let left = try lhs.resourceValues(forKeys: [.volumeIdentifierKey]).volumeIdentifier as? NSObject
        let right = try rhs.resourceValues(forKeys: [.volumeIdentifierKey]).volumeIdentifier as? NSObject
        return left?.isEqual(right) == true
    }

    private struct InstalledMarker: Codable, Equatable {
        let manifest: LocalModelManifest
        let installedAt: Date
    }
}

private extension JSONEncoder {
    static var localModelEncoder: JSONEncoder {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        return encoder
    }
}

private extension JSONDecoder {
    static var localModelDecoder: JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }
}
