import SwiftUI
import SwiftData
import Charts

struct AnalyticsView: View {
    @Query(sort: [SortDescriptor(\LedgerTransaction.occurredAt)]) private var allTransactions: [LedgerTransaction]
    @Query(sort: [SortDescriptor(\LedgerCategory.sortOrder)]) private var categories: [LedgerCategory]
    @State private var kind: TransactionKind = .expense
    @State private var period: AnalyticsPeriod = .month
    @State private var anchor = Date.now
    @State private var selectedCategory: CategorySlice?
    @State private var showMonthPicker = false

    private var categoryMap: [UUID: LedgerCategory] { Dictionary(uniqueKeysWithValues: categories.map { ($0.id, $0) }) }
    private var interval: DateInterval { interval(for: anchor) }
    private var current: [LedgerTransaction] { allTransactions.filter { interval.contains($0.occurredAt) } }
    private var selected: [LedgerTransaction] { current.filter { $0.kind == kind } }
    private var total: Int64 { selected.reduce(0) { $0 + $1.amountMinor } }
    private var buckets: [TrendBucket] { buildBuckets() }
    private var average: Int64 { buckets.isEmpty ? 0 : total / Int64(buckets.count) }
    private var slices: [CategorySlice] { buildSlices() }

    var body: some View {
        NavigationStack {
            ZStack {
                LedgerTheme.ColorToken.header
                    .ignoresSafeArea()

                VStack(spacing: 0) {
                    analyticsHeader

                    ScrollView {
                        LazyVStack(spacing: LedgerTheme.Space.l) {
                            periodNavigator
                            trendCard
                            if total == 0 {
                                EmptyLedgerState(icon: "chart.line.downtrend.xyaxis", title: "这个周期还没有\(kind.title)", message: "新增明细后，趋势和分类排行会自动出现。")
                                    .padding(.horizontal, LedgerTheme.Space.l)
                            } else {
                                categoryCard
                                rankingCard
                                comparisonCard
                            }
                        }
                        .padding(.top, LedgerTheme.Space.l)
                        .padding(.bottom, LedgerTheme.Space.xl)
                    }
                    .background(LedgerTheme.ColorToken.page)
                }
            }
            .toolbar(.hidden, for: .navigationBar)
            .sheet(item: $selectedCategory) { slice in
                CategoryTransactionsSheet(slice: slice, interval: interval, transactions: allTransactions)
            }
        }
    }

    private var analyticsHeader: some View {
        VStack(spacing: LedgerTheme.Space.l) {
            Menu {
                ForEach(TransactionKind.allCases) { item in Button(item.title) { kind = item } }
            } label: {
                HStack(spacing: 6) {
                    Text(kind.title).font(.title2.bold())
                    Image(systemName: "chevron.down").font(.caption.bold())
                }.foregroundStyle(.primary)
            }
            PeriodSegment(selection: $period)
        }
        .padding(.horizontal, LedgerTheme.Space.l)
        .padding(.top, LedgerTheme.Space.m)
        .padding(.bottom, LedgerTheme.Space.l)
        .background(LedgerTheme.ColorToken.header)
    }

    private var periodNavigator: some View {
        HStack {
            Button { shift(-1) } label: { Image(systemName: "chevron.left") }.accessibilityLabel("上一个周期")
            Spacer()
            Button {
                showMonthPicker = true
            } label: {
                HStack(spacing: 5) {
                    Text(periodTitle)
                    Image(systemName: "chevron.down").font(.caption.bold())
                }
                .font(.headline)
                .foregroundStyle(.primary)
            }
            .accessibilityLabel("选择月份，当前\(periodTitle)")
            .buttonStyle(.plain)
            .popover(isPresented: $showMonthPicker) {
                AnalyticsMonthPicker(anchor: $anchor, period: $period)
                    .presentationCompactAdaptation(.popover)
            }
            Spacer()
            Button { shift(1) } label: { Image(systemName: "chevron.right") }.accessibilityLabel("下一个周期")
                .disabled(interval.end > Date.now && Calendar.current.isDate(anchor, equalTo: .now, toGranularity: component))
        }
        .padding(.horizontal, LedgerTheme.Space.xl)
    }

    private var trendCard: some View {
        LedgerCard {
            VStack(alignment: .leading, spacing: LedgerTheme.Space.m) {
                HStack(alignment: .firstTextBaseline) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("总\(kind.title)").font(.caption).foregroundStyle(.secondary)
                        Text(MoneyCodec.currency(minor: total)).font(.title2.bold()).monospacedDigit()
                    }
                    Spacer()
                    VStack(alignment: .trailing, spacing: 3) {
                        Text("平均值").font(.caption).foregroundStyle(.secondary)
                        Text(MoneyCodec.currency(minor: average)).font(.subheadline.weight(.semibold)).monospacedDigit()
                    }
                }
                Chart(buckets) { point in
                    LineMark(x: .value("周期", point.date), y: .value("金额", point.amountMinor))
                        .foregroundStyle(LedgerTheme.ColorToken.brand)
                        .interpolationMethod(.monotone)
                    PointMark(x: .value("周期", point.date), y: .value("金额", point.amountMinor))
                        .foregroundStyle(point.amountMinor > 0 ? LedgerTheme.ColorToken.brand : Color.secondary.opacity(0.45))
                        .symbolSize(point.amountMinor > 0 ? 35 : 18)
                    RuleMark(y: .value("平均值", average))
                        .foregroundStyle(Color.secondary.opacity(0.5))
                        .lineStyle(StrokeStyle(lineWidth: 1, dash: [5, 5]))
                }
                .chartYAxis(.hidden)
                .chartXAxis {
                    AxisMarks(values: .automatic(desiredCount: 6)) { _ in AxisValueLabel(format: period == .year ? .dateTime.month() : .dateTime.day()) }
                }
                .frame(height: 190)
                .accessibilityLabel("\(periodTitle)\(kind.title)趋势，总额\(MoneyCodec.currency(minor: total))")
            }
        }
        .padding(.horizontal, LedgerTheme.Space.l)
    }

    private var categoryCard: some View {
        LedgerCard {
            VStack(alignment: .leading, spacing: LedgerTheme.Space.l) {
                Text("分类构成").font(.headline)
                HStack(spacing: LedgerTheme.Space.xl) {
                    Chart(slices.prefix(6)) { slice in
                        SectorMark(angle: .value("金额", slice.amountMinor), innerRadius: .ratio(0.62), angularInset: 2)
                            .foregroundStyle(Color(hex: slice.colorHex))
                    }
                    .frame(width: 150, height: 150)
                    .chartBackground { _ in
                        VStack(spacing: 2) {
                            Text(kind.title).font(.caption).foregroundStyle(.secondary)
                            Text(MoneyCodec.formatted(minor: total)).font(.headline).monospacedDigit()
                        }
                    }
                    VStack(alignment: .leading, spacing: 9) {
                        ForEach(slices.prefix(5)) { slice in
                            HStack(spacing: 7) {
                                Circle().fill(Color(hex: slice.colorHex)).frame(width: 8, height: 8)
                                Text(slice.name).lineLimit(1)
                                Spacer()
                                Text(slice.percentage.formatted(.percent.precision(.fractionLength(1))))
                                    .monospacedDigit().foregroundStyle(.secondary)
                            }.font(.caption)
                        }
                    }
                }
            }
        }
        .padding(.horizontal, LedgerTheme.Space.l)
    }

    private var rankingCard: some View {
        LedgerCard {
            VStack(alignment: .leading, spacing: LedgerTheme.Space.l) {
                Text("\(kind.title)排行榜").font(.title3.bold())
                ForEach(slices) { slice in
                    Button { selectedCategory = slice } label: {
                        HStack(spacing: LedgerTheme.Space.m) {
                            CategoryBadge(category: categoryMap[slice.categoryID], size: 42)
                            VStack(alignment: .leading, spacing: 8) {
                                HStack {
                                    Text(slice.name).foregroundStyle(.primary)
                                    Text(slice.percentage.formatted(.percent.precision(.fractionLength(1))))
                                        .foregroundStyle(.secondary)
                                    Spacer()
                                    Text(MoneyCodec.formatted(minor: slice.amountMinor)).foregroundStyle(.primary).monospacedDigit()
                                }.font(.subheadline)
                                GeometryReader { geometry in
                                    Capsule().fill(Color.primary.opacity(0.07))
                                        .overlay(alignment: .leading) {
                                            Capsule().fill(LedgerTheme.ColorToken.brand)
                                                .frame(width: geometry.size.width * (Double(slice.amountMinor) / Double(max(slices.first?.amountMinor ?? 1, 1))))
                                        }
                                }.frame(height: 8)
                            }
                        }
                    }.buttonStyle(.plain)
                    if slice.id != slices.last?.id { Divider().padding(.leading, 54) }
                }
            }
        }
        .padding(.horizontal, LedgerTheme.Space.l)
    }

    private var comparisonCard: some View {
        let expense = current.filter { $0.kind == .expense }.reduce(0) { $0 + $1.amountMinor }
        let income = current.filter { $0.kind == .income }.reduce(0) { $0 + $1.amountMinor }
        return LedgerCard {
            VStack(alignment: .leading, spacing: LedgerTheme.Space.m) {
                Text("收支对比").font(.headline)
                ComparisonBar(title: "收入", value: income, maximum: max(expense, income), color: LedgerTheme.ColorToken.income)
                ComparisonBar(title: "支出", value: expense, maximum: max(expense, income), color: LedgerTheme.ColorToken.expense)
            }
        }.padding(.horizontal, LedgerTheme.Space.l)
    }

    private func buildBuckets() -> [TrendBucket] {
        var calendar = Calendar.current
        calendar.timeZone = .current
        let bucketComponent: Calendar.Component = period == .year ? .month : .day
        var date = interval.start
        var result: [TrendBucket] = []
        while date < interval.end {
            let next = calendar.date(byAdding: bucketComponent, value: 1, to: date) ?? interval.end
            let value = selected.filter { $0.occurredAt >= date && $0.occurredAt < next }.reduce(0) { $0 + $1.amountMinor }
            result.append(TrendBucket(date: date, amountMinor: value))
            date = next
        }
        return result
    }

    private func buildSlices() -> [CategorySlice] {
        let grouped = Dictionary(grouping: selected, by: \.categoryID)
        return grouped.map { id, items in
            let amount = items.reduce(0) { $0 + $1.amountMinor }
            let category = categoryMap[id]
            return CategorySlice(categoryID: id, name: category?.name ?? "已停用分类", colorHex: category?.colorHex ?? "888888", amountMinor: amount, percentage: total == 0 ? 0 : Double(amount) / Double(total), kind: kind)
        }.sorted { $0.amountMinor > $1.amountMinor }
    }

    private var component: Calendar.Component { period == .week ? .weekOfYear : period == .month ? .month : .year }
    private func interval(for date: Date) -> DateInterval { Calendar.current.dateInterval(of: component, for: date)! }
    private func shift(_ value: Int) { if let date = Calendar.current.date(byAdding: component, value: value, to: anchor) { anchor = date } }
    private var periodTitle: String {
        switch period {
        case .week:
            return "\(interval.start.formatted(.dateTime.month().day()))–\(interval.end.addingTimeInterval(-1).formatted(.dateTime.month().day()))"
        case .month: return anchor.formatted(.dateTime.year().month().locale(Locale(identifier: "zh_CN")))
        case .year: return anchor.formatted(.dateTime.year().locale(Locale(identifier: "zh_CN")))
        }
    }
}

private struct AnalyticsMonthPicker: View {
    @Environment(\.dismiss) private var dismiss
    @Binding var anchor: Date
    @Binding var period: AnalyticsPeriod
    @State private var displayedYear: Int

    private let columns = Array(repeating: GridItem(.flexible(), spacing: 8), count: 3)
    private var calendar: Calendar { .current }
    private var selectedYear: Int { calendar.component(.year, from: anchor) }
    private var selectedMonth: Int { calendar.component(.month, from: anchor) }

    init(anchor: Binding<Date>, period: Binding<AnalyticsPeriod>) {
        _anchor = anchor
        _period = period
        _displayedYear = State(initialValue: Calendar.current.component(.year, from: anchor.wrappedValue))
    }

    var body: some View {
        VStack(spacing: LedgerTheme.Space.m) {
            HStack {
                Button { displayedYear -= 1 } label: { Image(systemName: "chevron.left") }
                    .accessibilityLabel("上一年")
                Spacer()
                Text("\(displayedYear)年").font(.headline)
                Spacer()
                Button { displayedYear += 1 } label: { Image(systemName: "chevron.right") }
                    .accessibilityLabel("下一年")
            }

            LazyVGrid(columns: columns, spacing: 8) {
                ForEach(1...12, id: \.self) { month in
                    let selected = displayedYear == selectedYear && month == selectedMonth
                    Button {
                        select(month)
                    } label: {
                        Text("\(month)月")
                            .font(.subheadline.weight(selected ? .bold : .regular))
                            .frame(maxWidth: .infinity, minHeight: 38)
                            .foregroundStyle(selected ? Color.black : Color.primary)
                            .background(selected ? LedgerTheme.ColorToken.brand : Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 10))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("\(displayedYear)年\(month)月")
                    .accessibilityAddTraits(selected ? .isSelected : [])
                }
            }
        }
        .padding(LedgerTheme.Space.m)
        .frame(width: 300)
    }

    private func select(_ month: Int) {
        var components = DateComponents()
        components.calendar = calendar
        components.timeZone = calendar.timeZone
        components.year = displayedYear
        components.month = month
        components.day = 1
        if let date = calendar.date(from: components) {
            anchor = date
            period = .month
        }
        dismiss()
    }
}

private struct TrendBucket: Identifiable {
    var id: Date { date }
    let date: Date
    let amountMinor: Int64
}

private struct CategorySlice: Identifiable {
    var id: UUID { categoryID }
    let categoryID: UUID
    let name: String
    let colorHex: String
    let amountMinor: Int64
    let percentage: Double
    let kind: TransactionKind
}

private struct ComparisonBar: View {
    let title: String
    let value: Int64
    let maximum: Int64
    let color: Color
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack { Text(title); Spacer(); Text(MoneyCodec.currency(minor: value)).monospacedDigit() }.font(.subheadline)
            GeometryReader { geometry in
                Capsule().fill(Color.primary.opacity(0.07))
                    .overlay(alignment: .leading) {
                        Capsule().fill(color).frame(width: maximum == 0 ? 0 : geometry.size.width * Double(value) / Double(maximum))
                    }
            }.frame(height: 9)
        }
    }
}

private struct CategoryTransactionsSheet: View {
    @Environment(\.dismiss) private var dismiss
    let slice: CategorySlice
    let interval: DateInterval
    let transactions: [LedgerTransaction]
    var body: some View {
        NavigationStack {
            List(transactions.filter { $0.categoryID == slice.categoryID && interval.contains($0.occurredAt) }) { item in
                HStack {
                    VStack(alignment: .leading) { Text(item.title); Text(item.occurredAt.formatted()).font(.caption).foregroundStyle(.secondary) }
                    Spacer(); AmountLabel(minor: item.amountMinor, kind: item.kind)
                }
            }
            .navigationTitle(slice.name)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("完成") { dismiss() } } }
        }
    }
}
