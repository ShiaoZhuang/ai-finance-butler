import XCTest
@testable import AIFinanceButler

final class MoneyTests: XCTestCase {
    func testStrictDecimalToMinorUnits() throws {
        XCTAssertEqual(try MoneyCodec.minorUnits(from: "46"), 4_600)
        XCTAssertEqual(try MoneyCodec.minorUnits(from: "¥46.5"), 4_650)
        XCTAssertEqual(try MoneyCodec.minorUnits(from: "1,234.56元"), 123_456)
    }

    func testRejectsInvalidPrecisionAndDirection() {
        XCTAssertThrowsError(try MoneyCodec.minorUnits(from: "12.345"))
        XCTAssertThrowsError(try MoneyCodec.minorUnits(from: "0"))
        XCTAssertThrowsError(try MoneyCodec.minorUnits(from: "-3"))
        XCTAssertThrowsError(try MoneyCodec.minorUnits(from: "随便"))
    }
}
