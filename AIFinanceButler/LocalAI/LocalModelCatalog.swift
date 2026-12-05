import Foundation

struct LocalModelCatalog: Sendable {
    private let manifestsByID: [String: LocalModelManifest]

    init(manifests: [LocalModelManifest]) throws {
        var result: [String: LocalModelManifest] = [:]
        for manifest in manifests {
            try manifest.validate()
            guard result[manifest.id] == nil else {
                throw LocalModelCatalogError.duplicateModelID(manifest.id)
            }
            result[manifest.id] = manifest
        }
        manifestsByID = result
    }

    var manifests: [LocalModelManifest] {
        manifestsByID.values.sorted { $0.id < $1.id }
    }

    func manifest(id: String) throws -> LocalModelManifest {
        guard let manifest = manifestsByID[id] else { throw LocalModelCatalogError.unknownModelID(id) }
        return manifest
    }

    static let production: LocalModelCatalog = {
        do { return try LocalModelCatalog(manifests: [.qwen35TwoBMLX4Bit]) }
        catch { preconditionFailure("Invalid built-in local model catalog: \(error)") }
    }()
}

enum LocalModelCatalogError: LocalizedError, Equatable {
    case duplicateModelID(String)
    case unknownModelID(String)

    var errorDescription: String? {
        switch self {
        case .duplicateModelID(let id): "本地模型 ID 重复：\(id)"
        case .unknownModelID(let id): "未找到本地模型：\(id)"
        }
    }
}

extension LocalModelManifest {
    static let qwen35TwoBMLX4Bit = LocalModelManifest(
        id: "qwen3.5-2b-mlx-4bit-v1",
        displayName: "Qwen3.5 2B 本地模型",
        upstreamModelID: "mlx-community/Qwen3.5-2B-MLX-4bit",
        artifactSource: .huggingFace,
        revisionSHA: "93760be4f1f69842a46bc13dbdc0f19e291392a3",
        quantization: "MLX affine 4-bit, group size 64",
        license: "Apache-2.0",
        expectedDownloadBytes: 1_749_079_691,
        expectedInstalledBytes: 1_749_079_691,
        minimumOS: "26.0",
        supportedLanguages: ["zh-Hans", "zh-Hant", "en"],
        capabilities: [.textGeneration, .structuredLedgerExtraction],
        files: [
            .init(relativePath: "chat_template.jinja", byteCount: 7_755, sha256: "273d8e0e683b885071fb17e08d71e5f2a5ddfb5309756181681de4f5a1822d80"),
            .init(relativePath: "config.json", byteCount: 3_113, sha256: "beb7fc5a6e0405fe332821cf1a8ef7b69bb390a8c8933171647de5579debf949"),
            .init(relativePath: "model.safetensors", byteCount: 1_722_271_785, sha256: "713fe7e5d3c3965f7106b0d0ee17615f7869c23c8d327996df8c1196fbcf07d5"),
            .init(relativePath: "model.safetensors.index.json", byteCount: 81_722, sha256: "8294c05cca7d53a6c33e3db2b379539bd296d054e0b689711b16b6ac93c7e49d"),
            .init(relativePath: "preprocessor_config.json", byteCount: 390, sha256: "27225450ac9c6529872ee1924fcb0962ff5634834f817040f444118116f4e516"),
            .init(relativePath: "processor_config.json", byteCount: 1_300, sha256: "14932921ca485d458a04dafd8069fbb0a4505622a48208d19ed247115801385b"),
            .init(relativePath: "tokenizer.json", byteCount: 19_989_343, sha256: "87a7830d63fcf43bf241c3c5242e96e62dd3fdc29224ca26fed8ea333db72de4"),
            .init(relativePath: "tokenizer_config.json", byteCount: 1_139, sha256: "e98f1901ac6f0adff67b1d540bfa0c36ac1a0cf59eb72ed78146ef89aafa1182"),
            .init(relativePath: "video_preprocessor_config.json", byteCount: 385, sha256: "7768af27c1fafa9cc9011c1dc20067e03f8915e03b63504550e11d5066986d13"),
            .init(relativePath: "vocab.json", byteCount: 6_722_759, sha256: "ce99b4cb2983d118806ce0a8b777a35b093e2000a503ebde25853284c9dfa003")
        ],
        promptTemplateVersion: "ledger-json-1.0",
        schemaVersion: "1.0"
    )
}
