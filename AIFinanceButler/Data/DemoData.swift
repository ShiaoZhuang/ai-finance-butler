import Foundation

enum DemoData {
    @MainActor
    static func loadIfEmpty(repository: SwiftDataLedgerRepository, now: Date = .now) throws {
        guard try repository.recent(limit: 1).isEmpty else { return }
        let categories = try repository.categories(kind: nil, enabledOnly: true)
        func id(_ name: String, _ kind: TransactionKind) -> UUID {
            categories.first { $0.name == name && $0.kind == kind }!.id
        }
        let calendar = Calendar.current
        let rows: [(Int, TransactionKind, Int64, String, String)] = [
            (0, .expense, 3200, "餐饮", "午饭"),
            (-1, .expense, 1850, "交通", "回家打车"),
            (-2, .expense, 4600, "餐饮", "好利来熔浆蛋糕"),
            (-4, .expense, 2590, "蔬菜水果", "水果"),
            (-6, .income, 18_000_00, "工资", "本月工资")
        ]
        let drafts = rows.map { offset, kind, amount, category, title in
            TransactionDraft(
                kind: kind,
                amountMinor: amount,
                occurredAt: calendar.date(byAdding: .day, value: offset, to: now) ?? now,
                categoryID: id(category, kind),
                title: title,
                source: .manual
            )
        }
        _ = try repository.insert(drafts, requestID: nil)
    }
}
