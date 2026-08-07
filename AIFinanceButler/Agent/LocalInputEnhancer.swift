import Foundation

/// 本地输入增强层：在把用户文本交给本地模型前，
/// 确定性完成中文金额转写与相对日期展开，降低小模型的数字与日期算术负担。
/// 不改变对话记录中的用户原话，也不绕过任何校验器。
enum LocalInputEnhancer {
    static func enhance(_ text: String, now: Date, timeZone: TimeZone) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let expandedDate = ChineseDateExpander.expand(text, now: now, calendar: calendar)
        return ChineseAmountNormalizer.normalize(expandedDate)
    }
}
