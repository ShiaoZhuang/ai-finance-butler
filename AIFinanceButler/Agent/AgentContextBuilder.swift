import Foundation

@MainActor
struct AgentContextBuilder {
    let repository: SwiftDataLedgerRepository

    func build(now: Date = .now) throws -> AgentContext {
        let categories = try repository.categories(kind: nil, enabledOnly: true).map {
            AgentCategoryContext(id: $0.id, name: $0.name, kind: $0.kind, aliases: $0.aliases)
        }
        let categoryNames = Dictionary(uniqueKeysWithValues: categories.map { ($0.id, $0.name) })
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        formatter.timeZone = .current
        let recent = try repository.recent(limit: 10).map {
            AgentRecentContext(
                id: $0.id,
                kind: $0.kind,
                amount: MoneyCodec.decimalString(minor: $0.amountMinor),
                title: $0.title,
                categoryName: categoryNames[$0.categoryID] ?? "已停用分类",
                occurredAt: formatter.string(from: $0.occurredAt)
            )
        }
        return AgentContext(
            now: now,
            timeZoneIdentifier: TimeZone.current.identifier,
            localeIdentifier: Locale.current.identifier,
            currencyCode: "CNY",
            categories: categories,
            recent: recent
        )
    }
}
