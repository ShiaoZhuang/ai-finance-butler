import SwiftUI

struct CategoryBadge: View {
    let category: LedgerCategory?
    var size: CGFloat = 44

    var body: some View {
        ZStack {
            Circle().fill(LedgerTheme.ColorToken.iconBackground)
            Image(systemName: category?.symbolName ?? "questionmark")
                .font(.system(size: size * 0.42, weight: .medium))
                .foregroundStyle(Color(hex: category?.colorHex ?? "888888"))
        }
        .frame(width: size, height: size)
        .accessibilityLabel(category?.name ?? "未知分类")
    }
}

struct LedgerCard<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        content
            .padding(LedgerTheme.Space.l)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(LedgerTheme.ColorToken.card, in: RoundedRectangle(cornerRadius: LedgerTheme.Radius.card, style: .continuous))
    }
}

struct EmptyLedgerState: View {
    let icon: String
    let title: String
    let message: String

    var body: some View {
        VStack(spacing: LedgerTheme.Space.m) {
            Image(systemName: icon)
                .font(.system(size: 42, weight: .light))
                .foregroundStyle(LedgerTheme.ColorToken.brand)
            Text(title).font(.headline)
            Text(message)
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
        .padding(.vertical, 44)
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .combine)
    }
}

struct PeriodSegment: View {
    @Binding var selection: AnalyticsPeriod

    var body: some View {
        HStack(spacing: 3) {
            ForEach(AnalyticsPeriod.allCases) { item in
                Button {
                    withAnimation(LedgerTheme.ease) { selection = item }
                } label: {
                    Text(item.rawValue)
                        .font(.subheadline.weight(selection == item ? .semibold : .regular))
                        .foregroundStyle(selection == item ? Color(uiColor: .systemBackground) : .primary)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 8)
                        .background(selection == item ? Color.primary : .clear, in: Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(selection == item ? .isSelected : [])
            }
        }
        .padding(4)
        .overlay(Capsule().stroke(Color.primary.opacity(0.5), lineWidth: 1))
    }
}

struct AmountLabel: View {
    let minor: Int64
    let kind: TransactionKind
    var font: Font = .body.weight(.semibold)

    var body: some View {
        Text(MoneyCodec.formatted(minor: minor, signed: kind))
            .font(font)
            .monospacedDigit()
            .foregroundStyle(kind == .expense ? LedgerTheme.ColorToken.expense : LedgerTheme.ColorToken.income)
            .accessibilityLabel("\(kind.title)\(MoneyCodec.currency(minor: minor))")
    }
}
