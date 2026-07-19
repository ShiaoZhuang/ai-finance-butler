import Foundation
import SwiftData
import SwiftUI
import UniformTypeIdentifiers

struct BackupPackage: Codable {
    let schemaVersion: String
    let exportedAt: Date
    let categories: [CategoryRecord]
    let transactions: [TransactionRecord]

    enum CodingKeys: String, CodingKey {
        case schemaVersion = "schema_version"
        case exportedAt = "exported_at"
        case categories, transactions
    }
}

struct CategoryRecord: Codable {
    let id: UUID
    let kind: TransactionKind
    let name: String
    let symbolName: String
    let colorHex: String
    let isDefault: Bool
    let isEnabled: Bool
    let sortOrder: Int
    let aliases: [String]
}

struct TransactionRecord: Codable {
    let id: UUID
    let kind: TransactionKind
    let amountMinor: Int64
    let currencyCode: String
    let occurredAt: Date
    let categoryID: UUID
    let title: String
    let merchant: String?
    let note: String?
    let source: TransactionSource
    let originalInput: String?
    let aiConfidence: Double?
    let clientRequestID: UUID?
    let createdAt: Date
    let updatedAt: Date
}

@MainActor
enum BackupService {
    static func json(repository: SwiftDataLedgerRepository) throws -> Data {
        let package = BackupPackage(
            schemaVersion: "1.0",
            exportedAt: .now,
            categories: try repository.categories(kind: nil, enabledOnly: false).map {
                CategoryRecord(id: $0.id, kind: $0.kind, name: $0.name, symbolName: $0.symbolName, colorHex: $0.colorHex, isDefault: $0.isDefault, isEnabled: $0.isEnabled, sortOrder: $0.sortOrder, aliases: $0.aliases)
            },
            transactions: try repository.recent(limit: 100_000).map {
                TransactionRecord(id: $0.id, kind: $0.kind, amountMinor: $0.amountMinor, currencyCode: $0.currencyCode, occurredAt: $0.occurredAt, categoryID: $0.categoryID, title: $0.title, merchant: $0.merchant, note: $0.note, source: $0.source, originalInput: $0.originalInput, aiConfidence: $0.aiConfidence, clientRequestID: $0.clientRequestID, createdAt: $0.createdAt, updatedAt: $0.updatedAt)
            }
        )
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        encoder.dateEncodingStrategy = .iso8601
        return try encoder.encode(package)
    }

    static func csv(repository: SwiftDataLedgerRepository) throws -> Data {
        let categories = try repository.categories(kind: nil, enabledOnly: false)
        let names = Dictionary(uniqueKeysWithValues: categories.map { ($0.id, $0.name) })
        var lines = ["id,type,amount,currency,occurred_at,category,title,merchant,note,source"]
        let iso = ISO8601DateFormatter()
        for item in try repository.recent(limit: 100_000).reversed() {
            let values = [
                item.id.uuidString, item.kind.rawValue, MoneyCodec.decimalString(minor: item.amountMinor), item.currencyCode,
                iso.string(from: item.occurredAt), names[item.categoryID] ?? "", item.title,
                item.merchant ?? "", item.note ?? "", item.source.rawValue
            ]
            lines.append(values.map(csvField).joined(separator: ","))
        }
        return Data(("\u{FEFF}" + lines.joined(separator: "\n")).utf8)
    }

    static func importJSON(_ data: Data, context: ModelContext) throws -> Int {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let package = try decoder.decode(BackupPackage.self, from: data)
        guard package.schemaVersion == "1.0" else { throw BackupError.unsupportedSchema }
        guard package.transactions.allSatisfy({ $0.amountMinor > 0 && !$0.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }) else {
            throw BackupError.invalidRecord
        }
        let referenced = Set(package.transactions.map(\.categoryID))
        let supplied = Set(package.categories.map(\.id))
        guard referenced.isSubset(of: supplied) else { throw BackupError.missingCategory }

        let existingCategories = Set(try context.fetch(FetchDescriptor<LedgerCategory>()).map(\.id))
        for record in package.categories where !existingCategories.contains(record.id) {
            context.insert(LedgerCategory(id: record.id, kind: record.kind, name: record.name, symbolName: record.symbolName, colorHex: record.colorHex, isDefault: record.isDefault, isEnabled: record.isEnabled, sortOrder: record.sortOrder, aliases: record.aliases))
        }
        let existingTransactions = Set(try context.fetch(FetchDescriptor<LedgerTransaction>()).map(\.id))
        var count = 0
        for record in package.transactions where !existingTransactions.contains(record.id) {
            let item = LedgerTransaction(id: record.id, kind: record.kind, amountMinor: record.amountMinor, currencyCode: record.currencyCode, occurredAt: record.occurredAt, categoryID: record.categoryID, title: record.title, merchant: record.merchant, note: record.note, source: .imported, originalInput: record.originalInput, aiConfidence: record.aiConfidence, clientRequestID: record.clientRequestID)
            item.createdAt = record.createdAt
            item.updatedAt = record.updatedAt
            context.insert(item)
            count += 1
        }
        do { try context.save(); return count }
        catch { context.rollback(); throw error }
    }

    private static func csvField(_ value: String) -> String {
        "\"\(value.replacingOccurrences(of: "\"", with: "\"\""))\""
    }
}

enum BackupError: LocalizedError {
    case unsupportedSchema
    case invalidRecord
    case missingCategory
    var errorDescription: String? {
        switch self {
        case .unsupportedSchema: "备份版本暂不支持"
        case .invalidRecord: "备份包含无效账目"
        case .missingCategory: "备份缺少账目所引用的分类"
        }
    }
}

struct LedgerFileDocument: FileDocument {
    static var readableContentTypes: [UTType] { [.json, .commaSeparatedText] }
    let data: Data
    let type: UTType

    init(data: Data, type: UTType) { self.data = data; self.type = type }
    init(configuration: ReadConfiguration) throws { data = configuration.file.regularFileContents ?? Data(); type = configuration.contentType }
    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper { FileWrapper(regularFileWithContents: data) }
}
