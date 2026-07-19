import SwiftUI

enum LedgerTheme {
    enum ColorToken {
        static let brand = Color(hex: "F4B21A")
        static let brandSoft = Color(hex: "FFF3C9")
        static let header = Color(light: Color(hex: "FFD85C"), dark: Color(hex: "342D1D"))
        static let page = Color(light: Color(hex: "F7F6F2"), dark: Color(hex: "11110F"))
        static let card = Color(light: .white, dark: Color(hex: "1D1C18"))
        static let expense = Color(light: Color(hex: "A44C35"), dark: Color(hex: "F49A82"))
        static let income = Color(light: Color(hex: "13785B"), dark: Color(hex: "68C9A8"))
        static let line = Color.primary.opacity(0.08)
        static let iconBackground = Color.primary.opacity(0.055)
    }

    enum Space {
        static let xs: CGFloat = 4
        static let s: CGFloat = 8
        static let m: CGFloat = 12
        static let l: CGFloat = 16
        static let xl: CGFloat = 24
        static let xxl: CGFloat = 32
    }

    enum Radius {
        static let small: CGFloat = 10
        static let card: CGFloat = 20
        static let composer: CGFloat = 24
    }

    static let ease = Animation.snappy(duration: 0.28)
}

extension Color {
    init(hex: String) {
        let value = UInt64(hex.filter(\.isHexDigit), radix: 16) ?? 0
        let r = Double((value >> 16) & 0xff) / 255
        let g = Double((value >> 8) & 0xff) / 255
        let b = Double(value & 0xff) / 255
        self.init(red: r, green: g, blue: b)
    }

    init(light: Color, dark: Color) {
        self.init(uiColor: UIColor { traits in
            traits.userInterfaceStyle == .dark ? UIColor(dark) : UIColor(light)
        })
    }
}
