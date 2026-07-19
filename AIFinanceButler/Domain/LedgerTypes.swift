import Foundation

enum TransactionKind: String, Codable, CaseIterable, Identifiable {
    case expense
    case income

    var id: String { rawValue }
    var title: String { self == .expense ? "支出" : "收入" }
    var sign: String { self == .expense ? "−" : "+" }
}

enum TransactionSource: String, Codable, CaseIterable {
    case manual
    case ai
    case imported
}

enum AgentIntent: String, Codable {
    case create
    case update
    case delete
    case clarify
    case noAction = "no_action"
}

enum AgentAction: String, Codable {
    case create
    case update
    case delete
}

enum ConversationOutcome: String, Codable {
    case completed
    case pending
    case clarified
    case noAction
    case failed

    var title: String {
        switch self {
        case .completed: "已完成"
        case .pending: "待确认"
        case .clarified: "待补充"
        case .noAction: "仅查询"
        case .failed: "未完成"
        }
    }
}

enum AnalyticsPeriod: String, CaseIterable, Identifiable {
    case week = "周"
    case month = "月"
    case year = "年"
    var id: String { rawValue }
}

struct MonthWindow: Equatable {
    let start: Date
    let end: Date

    static func containing(_ date: Date, calendar: Calendar = .current) -> MonthWindow {
        let interval = calendar.dateInterval(of: .month, for: date)!
        return MonthWindow(start: interval.start, end: interval.end)
    }
}
