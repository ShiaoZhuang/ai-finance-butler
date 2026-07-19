import XCTest
import SwiftData
@testable import AIFinanceButler

@MainActor
final class CategoryRepositoryTests: XCTestCase {
    func testDefaultCategorySeedingIsIdempotentAndComplete() throws {
        let container = try ModelContainerFactory.make(inMemory: true)
        try CategoryCatalog.seedIfNeeded(in: container.mainContext)
        try CategoryCatalog.seedIfNeeded(in: container.mainContext)
        let rows = try container.mainContext.fetch(FetchDescriptor<LedgerCategory>())
        XCTAssertEqual(rows.count, 37)
        XCTAssertEqual(rows.filter { $0.kind == .expense }.count, 32)
        XCTAssertEqual(rows.filter { $0.kind == .income }.count, 5)
        XCTAssertEqual(Set(rows.map(\.id)).count, 37)
    }

    func testDisabledCategoryIsRejectedForNewTransaction() throws {
        let ledger = try TestLedger()
        let category = try ledger.category("餐饮")
        category.isEnabled = false
        try ledger.repository.save(category)
        let draft = TransactionDraft(kind: .expense, amountMinor: 100, occurredAt: .now, categoryID: category.id, title: "测试", source: .manual)
        XCTAssertThrowsError(try ledger.repository.insert([draft], requestID: nil))
    }
}
