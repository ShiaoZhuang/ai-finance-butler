import XCTest
@testable import AIFinanceButler

@MainActor
final class SummaryTests: XCTestCase {
    func testIncomeExpenseSummaryUsesMinorUnits() throws {
        let ledger = try TestLedger()
        let food = try ledger.category("餐饮")
        let salary = try ledger.category("工资", kind: .income)
        let now = Date()
        let drafts = [
            TransactionDraft(kind: .expense, amountMinor: 4_650, occurredAt: now, categoryID: food.id, title: "蛋糕", source: .manual),
            TransactionDraft(kind: .income, amountMinor: 18_000_00, occurredAt: now, categoryID: salary.id, title: "工资", source: .manual)
        ]
        _ = try ledger.repository.insert(drafts, requestID: nil)
        let summary = try ledger.repository.summary(in: .containing(now))
        XCTAssertEqual(summary.expenseMinor, 4_650)
        XCTAssertEqual(summary.incomeMinor, 18_000_00)
        XCTAssertEqual(summary.balanceMinor, 17_953_50)
    }
}
