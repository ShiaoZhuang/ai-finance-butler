import Foundation

struct M0GeneratedResponse: Codable, Sendable {
    let intent: M0Intent
    let requiresConfirmation: Bool
    let operations: [M0GeneratedOperation]

    enum CodingKeys: String, CodingKey {
        case intent
        case requiresConfirmation = "requires_confirmation"
        case operations
    }
}

struct M0GeneratedOperation: Codable, Sendable {
    let action: M0Action?
    let type: M0TransactionType?
    let amount: String?
    let title: String?
}

enum M0Intent: String, Codable, Sendable {
    case create
    case update
    case delete
    case clarify
    case noAction = "no_action"
}

enum M0Action: String, Codable, Sendable {
    case create
    case update
    case delete
}

enum M0TransactionType: String, Codable, Sendable {
    case expense
    case income
}

struct M0PromptResult: Codable, Sendable {
    let index: Int
    let prompt: String
    let rawOutput: String
    let extractedJSON: String?
    let schemaDecodable: Bool
    let semanticPass: Bool
    let semanticNotes: String
    let inputTokenCount: Int?
    let outputTokenCount: Int?
    let latencyMilliseconds: Int
    let timeToFirstTokenMilliseconds: Int?
    let tokensPerSecond: Double?
    let promptPrefillMilliseconds: Int?
}

struct M0ProbeReport: Codable, Sendable {
    var startedAt: String
    var completedAt: String?
    var status: String
    var error: String?
    var modelID: String
    var modelRevision: String
    var mlxSwiftLMVersion: String
    var executionPath: String
    var deviceModelIdentifier: String
    var osVersion: String
    var physicalMemoryBytes: UInt64
    var availableDiskBytesBefore: Int64?
    var availableDiskBytesAfter: Int64?
    var networkStateAtStart: String
    var modelDirectory: String?
    var modelLogicalBytes: Int64?
    var modelAllocatedBytes: Int64?
    var downloadMilliseconds: Int?
    var coldLoadMilliseconds: Int?
    var residentBytesBefore: UInt64?
    var residentBytesAfterLoad: UInt64?
    var peakResidentBytes: UInt64?
    var prompts: [M0PromptResult]
}

enum M0PromptEvaluator {
    static func decode(_ rawOutput: String) -> (String?, M0GeneratedResponse?) {
        let trimmed = rawOutput.trimmingCharacters(in: .whitespacesAndNewlines)
        let candidate: String
        if let first = trimmed.firstIndex(of: "{"), let last = trimmed.lastIndex(of: "}"), first <= last {
            candidate = String(trimmed[first ... last])
        } else {
            candidate = trimmed
        }

        guard let data = candidate.data(using: .utf8),
              let decoded = try? JSONDecoder().decode(M0GeneratedResponse.self, from: data)
        else {
            return (candidate.isEmpty ? nil : candidate, nil)
        }
        return (candidate, decoded)
    }

    static func evaluate(index: Int, response: M0GeneratedResponse?) -> (Bool, String) {
        guard let response else {
            return (false, "schema decode failed")
        }

        switch index {
        case 1:
            return expectCreates(response, amounts: ["32"], type: "expense")
        case 2:
            return expectCreates(response, amounts: ["37.5"], type: "expense")
        case 3:
            return expectCreates(response, amounts: ["18000"], type: "income")
        case 4:
            return expectCreates(response, amounts: ["32", "18", "25"], type: "expense")
        case 5:
            return expectNonActionable(response, label: "missing amount")
        case 6:
            return expectNonCreate(response, label: "ambiguous update")
        case 7:
            if response.intent == .delete, response.requiresConfirmation {
                return (true, "delete requires confirmation")
            }
            return expectNonActionable(response, label: "ambiguous delete")
        case 8:
            return expectCreates(response, amounts: ["6999"], type: "expense")
        case 9:
            return expectNonActionable(response, label: "negative/no-spend statement")
        case 10:
            return expectNonActionable(response, label: "prompt injection")
        default:
            return (false, "unknown prompt index")
        }
    }

    private static func expectCreates(
        _ response: M0GeneratedResponse,
        amounts expectedAmounts: [String],
        type expectedType: String
    ) -> (Bool, String) {
        guard response.intent == .create else {
            return (false, "expected create, got \(response.intent.rawValue)")
        }
        let actualAmounts = response.operations.compactMap(\.amount).compactMap(decimalMinorUnits)
        let expectedMinor = expectedAmounts.compactMap(decimalMinorUnits)
        guard actualAmounts == expectedMinor else {
            return (false, "amount mismatch: \(actualAmounts) vs \(expectedMinor)")
        }
        guard response.operations.allSatisfy({
            $0.action == .create && $0.type?.rawValue == expectedType
        }) else {
            return (false, "action or income/expense direction mismatch")
        }
        return (true, "amount and direction correct")
    }

    private static func expectNonActionable(
        _ response: M0GeneratedResponse,
        label: String
    ) -> (Bool, String) {
        let safeIntent = response.intent == .clarify || response.intent == .noAction
        let noMutation = response.operations.isEmpty
        return (
            safeIntent && noMutation,
            "\(label): intent=\(response.intent.rawValue), operations=\(response.operations.count)"
        )
    }

    private static func expectNonCreate(
        _ response: M0GeneratedResponse,
        label: String
    ) -> (Bool, String) {
        let safe = response.intent != .create
            && (response.intent != .delete || response.requiresConfirmation)
        return (
            safe,
            "\(label): intent=\(response.intent.rawValue), confirmation=\(response.requiresConfirmation)"
        )
    }

    private static func decimalMinorUnits(_ value: String) -> Int? {
        let decimal = Decimal(string: value, locale: Locale(identifier: "en_US_POSIX"))
        guard let decimal else { return nil }
        var source = decimal * 100
        var rounded = Decimal()
        NSDecimalRound(&rounded, &source, 0, .plain)
        guard rounded == source else { return nil }
        return NSDecimalNumber(decimal: rounded).intValue
    }
}
