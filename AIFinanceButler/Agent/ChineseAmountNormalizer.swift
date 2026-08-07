import Foundation

/// 本地确定性中文金额转写：把口语/大写中文金额转成阿拉伯数字字符串，
/// 在发给本地模型前完成，降低小模型对中文数字的识别负担。
/// 规则严格保守：只处理有单位（块/元/毛/角/分）或明确金额动词（花了/付了…）的短语；
/// 裸中文数字（如“一万八”“三千五”）不做本地转写，避免误伤“三斤苹果”等非金额语境。
enum ChineseAmountNormalizer {
    static func normalize(_ text: String) -> String {
        var result = text
        for pattern in patterns {
            result = apply(pattern, to: result)
        }
        return result
    }

    /// 数字与单位之间允许空格（真实口语输入如“18 块 9 毛 7”）。
    private static let patternStrings = [
        // 中文 块/元 + 毛/角 + 分（含 X块Y毛、X元Y毛）
        #"([零一二两三四五六七八九十百千万亿]+)\s*块\s*([零一二两三四五六七八九十百千万亿]+)\s*(毛|角)\s*([零一二两三四五六七八九十百千万亿]+)?\s*分?"#,
        #"([零一二两三四五六七八九十百千万亿]+)\s*元\s*([零一二两三四五六七八九十百千万亿]+)\s*(毛|角)\s*([零一二两三四五六七八九十百千万亿]+)?\s*分?"#,
        // 数字 块/元 + 毛/角 + 分
        #"([0-9]+(?:\.[0-9]+)?)\s*块\s*([0-9]+)\s*(毛|角)\s*([0-9]+)?\s*分?"#,
        #"([0-9]+(?:\.[0-9]+)?)\s*元\s*([0-9]+)\s*(毛|角)\s*([0-9]+)?\s*分?"#,
        // 中文 X块Y / X元Y（口语小数，如 十八块五=18.5、二十三元五=23.5）
        #"([零一二两三四五六七八九十百千万亿]+)\s*块\s*([零一二两三四五六七八九十百千万亿]+)"#,
        #"([零一二两三四五六七八九十百千万亿]+)\s*元\s*([零一二两三四五六七八九十百千万亿]+)"#,
        // 数字 X块Y / X元Y
        #"([0-9]+(?:\.[0-9]+)?)\s*块\s*([0-9]+)"#,
        #"([0-9]+(?:\.[0-9]+)?)\s*元\s*([0-9]+)"#,
        // 中文/数字 毛/角 + 分
        #"([零一二两三四五六七八九十百千万亿]+)\s*(毛|角)\s*([零一二两三四五六七八九十百千万亿]+)?\s*分?"#,
        #"([0-9]+)\s*(毛|角)\s*([0-9]+)?\s*分?"#,
        // 中文整数：X块钱 / X块 / X元
        #"([零一二两三四五六七八九十百千万亿]+)\s*块\s*钱?"#,
        #"([零一二两三四五六七八九十百千万亿]+)\s*元"#,
        // 数字整数：X块
        #"([0-9]+(?:\.[0-9]+)?)\s*块"#,
        // 金额动词 + 裸中文数字（花了三十五）
        #"(花了|付了|给了|花了共|花了大概|花了差不多|花了约)\s*([零一二两三四五六七八九十百千万亿]+)"#
    ]

    private static let patterns: [NSRegularExpression] = patternStrings.map {
        try! NSRegularExpression(pattern: $0)
    }

    private static func apply(_ regex: NSRegularExpression, to text: String) -> String {
        let range = NSRange(text.startIndex..., in: text)
        var replacements: [(NSRange, String)] = []
        for match in regex.matches(in: text, range: range) {
            guard let replacement = replacement(for: regex, match: match, in: text) else { continue }
            replacements.append((match.range, replacement))
        }
        var result = text
        for (range, replacement) in replacements.reversed() {
            guard let swiftRange = Range(range, in: result) else { continue }
            result.replaceSubrange(swiftRange, with: replacement)
        }
        return result
    }

    private static func replacement(
        for regex: NSRegularExpression,
        match: NSTextCheckingResult,
        in text: String
    ) -> String? {
        func group(_ index: Int) -> String? {
            guard index < match.numberOfRanges,
                  let range = Range(match.range(at: index), in: text) else { return nil }
            return String(text[range])
        }

        let pattern = regex.pattern
        switch pattern {
        case _ where pattern.hasPrefix(#"([零一二两三四五六七八九十百千万亿]+)\s*块\s*([零一二两三四五六七八九十百千万亿]+)\s*(毛|角)"#),
             _ where pattern.hasPrefix(#"([零一二两三四五六七八九十百千万亿]+)\s*元\s*([零一二两三四五六七八九十百千万亿]+)\s*(毛|角)"#):
            guard let yuan = parseChineseInteger(group(1) ?? ""),
                  let jiao = parseChineseInteger(group(2) ?? "") else { return nil }
            let fen = parseChineseInteger(group(4) ?? "")
            return formatDecimal(Double(yuan), jiao: jiao, fen: fen)
        case _ where pattern.hasPrefix(#"([0-9]+(?:\.[0-9]+)?)\s*块\s*([0-9]+)\s*(毛|角)"#),
             _ where pattern.hasPrefix(#"([0-9]+(?:\.[0-9]+)?)\s*元\s*([0-9]+)\s*(毛|角)"#):
            guard let yuan = Double(group(1) ?? ""),
                  let jiao = Int(group(2) ?? "") else { return nil }
            let fen = Int(group(4) ?? "")
            return formatDecimal(yuan, jiao: jiao, fen: fen)
        case _ where pattern.hasPrefix(#"([零一二两三四五六七八九十百千万亿]+)\s*块\s*([零一二两三四五六七八九十百千万亿]+)"#),
             _ where pattern.hasPrefix(#"([零一二两三四五六七八九十百千万亿]+)\s*元\s*([零一二两三四五六七八九十百千万亿]+)"#):
            guard let yuan = parseChineseInteger(group(1) ?? ""),
                  let jiao = parseChineseInteger(group(2) ?? "") else { return nil }
            return formatDecimal(Double(yuan), jiao: jiao, fen: nil)
        case _ where pattern.hasPrefix(#"([0-9]+(?:\.[0-9]+)?)\s*块\s*([0-9]+)"#),
             _ where pattern.hasPrefix(#"([0-9]+(?:\.[0-9]+)?)\s*元\s*([0-9]+)"#):
            guard let yuan = Double(group(1) ?? ""),
                  let jiao = Int(group(2) ?? "") else { return nil }
            return formatDecimal(yuan, jiao: jiao, fen: nil)
        case _ where pattern.hasPrefix(#"([零一二两三四五六七八九十百千万亿]+)\s*(毛|角)"#):
            guard let jiao = parseChineseInteger(group(1) ?? "") else { return nil }
            let fen = parseChineseInteger(group(3) ?? "")
            return formatDecimal(0, jiao: jiao, fen: fen)
        case _ where pattern.hasPrefix(#"([0-9]+)\s*(毛|角)"#):
            guard let jiao = Int(group(1) ?? "") else { return nil }
            let fen = Int(group(3) ?? "")
            return formatDecimal(0, jiao: jiao, fen: fen)
        case _ where pattern.hasPrefix(#"([零一二两三四五六七八九十百千万亿]+)\s*块\s*钱?"#),
             _ where pattern.hasPrefix(#"([零一二两三四五六七八九十百千万亿]+)\s*元"#):
            guard let value = parseChineseInteger(group(1) ?? "") else { return nil }
            return String(value)
        case _ where pattern.hasPrefix(#"([0-9]+(?:\.[0-9]+)?)\s*块"#):
            guard let value = Double(group(1) ?? "") else { return nil }
            return formatWhole(value)
        case _ where pattern.hasPrefix(#"(花了|付了|给了|花了共|花了大概|花了差不多|花了约)\s*([零一二两三四五六七八九十百千万亿]+)"#):
            guard let verb = group(1), let value = parseChineseInteger(group(2) ?? "") else { return nil }
            return "\(verb)\(value)"
        default:
            return nil
        }
    }

    private static func formatDecimal(_ yuan: Double, jiao: Int?, fen: Int?) -> String {
        if let jiao, let fen {
            return trimmed(String(format: "%.2f", yuan + Double(jiao) / 10 + Double(fen) / 100))
        }
        if let jiao {
            return trimmed(String(format: "%.1f", yuan + Double(jiao) / 10))
        }
        return formatWhole(yuan)
    }

    private static func trimmed(_ value: String) -> String {
        guard value.contains(".") else { return value }
        var result = value
        while result.hasSuffix("0") { result.removeLast() }
        if result.hasSuffix(".") { result.removeLast() }
        return result
    }

    private static func formatWhole(_ value: Double) -> String {
        value == value.rounded() ? String(Int(value)) : String(value)
    }

    private static let digits: [Character: Int] = [
        "零": 0, "一": 1, "二": 2, "两": 2, "三": 3, "四": 4, "五": 5,
        "六": 6, "七": 7, "八": 8, "九": 9,
        "十": 10, "百": 100, "千": 1000, "万": 10_000, "亿": 100_000_000
    ]

    /// 解析中文整数（含口语省略：三千五=3500、一万八=18000、两百六十六=266）。
    static func parseChineseInteger(_ input: String) -> Int? {
        let trimmed = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        var result = 0
        var section = 0
        var current = 0
        for character in trimmed {
            guard let value = digits[character] else { return nil }
            if value == 0 {
                continue
            } else if value < 10 {
                current = value
            } else if value < 10_000 {
                current = (current == 0 ? 1 : current) * value
                section += current
                current = 0
            } else {
                section = (section == 0 ? current : section) * value
                result += section
                section = 0
                current = 0
            }
        }
        var parsed = result + section + current
        if let spoken = spokenOmissionValue(trimmed) {
            parsed = spoken
        }
        return parsed
    }

    /// 口语省略修正：X千Y / X百Y / X万Y（Y 为单个 1-9 数字）→ Y 表示 单位/10 倍。
    /// 例如 三千五=3500、一万八=18000；但 三千五百=3500 不修正、三千万=30000000 不修正。
    private static func spokenOmissionValue(_ trimmed: String) -> Int? {
        let units: [(Character, Int)] = [("千", 1000), ("百", 100), ("万", 10_000)]
        guard trimmed.count <= 4 else { return nil }
        for (unitChar, unit) in units {
            if let index = trimmed.firstIndex(of: unitChar) {
                let head = String(trimmed[..<index])
                let tail = String(trimmed[trimmed.index(after: index)...])
                guard let headValue = parseChineseInteger(head),
                      let tailValue = digits[tail.first ?? " "],
                      tailValue > 0, tailValue < 10, tail.count == 1 else { continue }
                return headValue * unit + tailValue * (unit / 10)
            }
        }
        return nil
    }
}
