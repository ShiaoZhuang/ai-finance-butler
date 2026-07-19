import Foundation

enum MoneyError: LocalizedError, Equatable {
    case empty
    case invalid
    case nonPositive
    case tooPrecise
    case overflow

    var errorDescription: String? {
        switch self {
        case .empty: "请输入金额"
        case .invalid: "金额格式不正确"
        case .nonPositive: "金额必须大于 0"
        case .tooPrecise: "人民币金额最多保留两位小数"
        case .overflow: "金额超出可记账范围"
        }
    }
}

enum MoneyCodec {
    static func minorUnits(from raw: String, locale: Locale = Locale(identifier: "zh_CN")) throws -> Int64 {
        let cleaned = raw
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "¥", with: "")
            .replacingOccurrences(of: "￥", with: "")
            .replacingOccurrences(of: "元", with: "")
            .replacingOccurrences(of: "块钱", with: "")
            .replacingOccurrences(of: "块", with: "")
            .replacingOccurrences(of: ",", with: "")
        guard !cleaned.isEmpty else { throw MoneyError.empty }
        guard let decimal = Decimal(string: cleaned, locale: Locale(identifier: "en_US_POSIX")) else {
            throw MoneyError.invalid
        }
        guard decimal > 0 else { throw MoneyError.nonPositive }

        var value = decimal
        var rounded = Decimal()
        NSDecimalRound(&rounded, &value, 2, .plain)
        guard rounded == decimal else { throw MoneyError.tooPrecise }

        let minor = rounded * 100
        let number = NSDecimalNumber(decimal: minor)
        guard number != .notANumber else { throw MoneyError.invalid }
        let exact = number.int64Value
        guard NSDecimalNumber(value: exact).decimalValue == minor else { throw MoneyError.overflow }
        return exact
    }

    static func decimalString(minor: Int64) -> String {
        let value = Decimal(minor) / 100
        return NSDecimalNumber(decimal: value).stringValue
    }

    static func formatted(minor: Int64, currencyCode: String = "CNY", signed kind: TransactionKind? = nil) -> String {
        let value = Decimal(minor) / 100
        let formatter = NumberFormatter()
        formatter.numberStyle = .decimal
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.minimumFractionDigits = minor % 100 == 0 ? 0 : 2
        formatter.maximumFractionDigits = 2
        let body = formatter.string(from: NSDecimalNumber(decimal: value)) ?? "0"
        return kind.map { $0.sign + body } ?? body
    }

    static func currency(minor: Int64) -> String {
        let value = Decimal(minor) / 100
        return value.formatted(.currency(code: "CNY").locale(Locale(identifier: "zh_CN")))
    }
}
