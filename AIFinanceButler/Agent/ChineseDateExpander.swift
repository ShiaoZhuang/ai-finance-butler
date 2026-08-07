import Foundation

/// 本地确定性相对日期展开：把“昨天/前天/上周五/昨天晚上”等相对词换算成绝对日期
/// 字符串（yyyy-MM-dd 或 yyyy-MM-dd HH:mm），在发给本地模型前完成，消除小模型的日期算术。
/// 只替换明确的相对日期短语；无法确定的部分原样保留。
enum ChineseDateExpander {
    static func expand(_ text: String, now: Date, calendar: Calendar = .current) -> String {
        guard !text.isEmpty else { return text }
        let (range, replacement) = findEarliestExpansion(in: text, now: now, calendar: calendar)
        guard let range else { return text }
        let head = String(text[..<range.lowerBound])
        let tail = String(text[range.upperBound...])
        return head + replacement + expand(tail, now: now, calendar: calendar)
    }

    /// 时段默认时间映射（不精确时刻，供模型直接使用）。
    private static let periodHours: [(String, Int)] = [
        ("凌晨", 1), ("半夜", 23), ("深夜", 23), ("晚上", 20), ("傍晚", 18),
        ("下午", 15), ("中午", 12), ("上午", 9), ("早上", 8), ("早晨", 8)
    ]

    private static func findEarliestExpansion(
        in text: String,
        now: Date,
        calendar: Calendar
    ) -> (Range<String.Index>?, String) {
        // 按长度降序匹配，长词优先（昨天中午 优先于 昨天）。
        var candidates: [(String, Int, Int?)] = [
            ("前天晚上", -2, 20), ("前天中午", -2, 12),
            ("昨天晚上", -1, 20), ("昨天晚饭", -1, 18), ("昨天中午", -1, 12), ("昨天上午", -1, 9),
            ("昨天下午", -1, 15), ("昨天早上", -1, 8), ("昨天夜里", -1, 23),
            ("昨天", -1, nil),
            ("今天中午", 0, 12), ("今天晚上", 0, 20), ("今天晚饭", 0, 18), ("今天早上", 0, 8),
            ("今天上午", 0, 9), ("今天下午", 0, 15), ("今天", 0, nil),
            ("大前天", -3, nil), ("前天", -2, nil),
        ]
        // 上周一~日 / 上上周X / 上上上周X
        for (index, weekday) in ["一", "二", "三", "四", "五", "六", "日", "天"].enumerated() {
            candidates.append(("上周\(weekday)", 0, nil))
            candidates.append(("上上周\(weekday)", -7, nil))
            candidates.append(("上上上周\(weekday)", -14, nil))
        }

        var best: (Range<String.Index>, String)? = nil
        for (keyword, dayOffset, hour) in candidates {
            guard let range = text.range(of: keyword) else { continue }
            let replacement = dateString(
                dayOffset: dayOffset,
                weekdayIndex: weekdayIndex(for: keyword),
                hour: hour,
                now: now,
                calendar: calendar
            )
            if best == nil || range.lowerBound < best!.0.lowerBound
                || (range.lowerBound == best!.0.lowerBound && keyword.count > keywordLength(of: best!.0, in: text)) {
                best = (range, replacement)
            }
        }
        guard let best else { return (nil, "") }
        return (best.0, best.1)
    }

    private static func keywordLength(of range: Range<String.Index>, in text: String) -> Int {
        text[range].count
    }

    private static func weekdayIndex(for keyword: String) -> Int? {
        guard keyword.hasPrefix("上上上周") || keyword.hasPrefix("上上周") || keyword.hasPrefix("上周") else {
            return nil
        }
        let day = keyword.suffix(1)
        return ["一", "二", "三", "四", "五", "六", "日", "天"].firstIndex(of: String(day))
    }

    private static func dateString(
        dayOffset: Int,
        weekdayIndex: Int?,
        hour: Int?,
        now: Date,
        calendar: Calendar
    ) -> String {
        var date = calendar.date(byAdding: .day, value: dayOffset, to: now) ?? now
        if let weekdayIndex {
            // 上周X = 本周之前的最近 X：先取最近 X 距今天的天数，再整体回退一周（+7）。
            // 周偏移按 dayOffset 累加（上上周=-7 → 再回退 7 天）。
            let todayWeekday = calendar.component(.weekday, from: now) // 1=周日
            let targetWeekday = (weekdayIndex + 2 - 1) % 7 + 1 // 0=周一 -> 2, 6=周日 -> 1
            var distance = (todayWeekday - targetWeekday + 7) % 7
            distance += 7 - dayOffset
            date = calendar.date(byAdding: .day, value: -distance, to: now) ?? now
        }
        let formatter = DateFormatter()
        formatter.calendar = calendar
        formatter.timeZone = calendar.timeZone
        formatter.locale = Locale(identifier: "en_US_POSIX")
        if let hour {
            formatter.dateFormat = "yyyy-MM-dd HH:mm"
            if let base = calendar.date(bySettingHour: hour, minute: 0, second: 0, of: date) {
                return formatter.string(from: base)
            }
        }
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter.string(from: date)
    }
}
