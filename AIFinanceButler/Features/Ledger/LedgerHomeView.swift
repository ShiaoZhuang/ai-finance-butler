import SwiftUI
import SwiftData
import UIKit

struct LedgerHomeView: View {
    @Environment(AppEnvironment.self) private var environment
    @Query(sort: [SortDescriptor(\LedgerTransaction.occurredAt, order: .reverse)]) private var allTransactions: [LedgerTransaction]
    @Query(sort: [SortDescriptor(\LedgerCategory.sortOrder)]) private var categories: [LedgerCategory]

    @State private var selectedMonth = Date.now
    @State private var searchText = ""
    @State private var filterKind: TransactionKind?
    @State private var showMonthPicker = false
    @State private var showNewTransaction = false
    @State private var showConversationHistory = false
    @State private var editingTransaction: LedgerTransaction?
    @State private var scrollTarget: UUID?
    @State private var deleteError: String?

    private var categoryMap: [UUID: LedgerCategory] { Dictionary(uniqueKeysWithValues: categories.map { ($0.id, $0) }) }
    private var monthWindow: MonthWindow { .containing(selectedMonth) }
    private var visibleTransactions: [LedgerTransaction] {
        allTransactions.filter { item in
            item.occurredAt >= monthWindow.start && item.occurredAt < monthWindow.end
            && (filterKind == nil || item.kind == filterKind)
            && matchesSearch(item)
        }
    }
    private var summary: LedgerSummary {
        visibleTransactions.reduce(into: LedgerSummary()) { value, item in
            if item.kind == .expense { value.expenseMinor += item.amountMinor }
            else { value.incomeMinor += item.amountMinor }
        }
    }
    private var groups: [(Date, [LedgerTransaction])] {
        let grouped = Dictionary(grouping: visibleTransactions) { Calendar.current.startOfDay(for: $0.occurredAt) }
        return grouped.keys.sorted(by: >).map { ($0, grouped[$0]!.sorted { $0.occurredAt > $1.occurredAt }) }
    }

    var body: some View {
        NavigationStack {
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(spacing: 0, pinnedViews: .sectionHeaders) {
                        LedgerMonthHeader(
                            selectedMonth: selectedMonth,
                            summary: summary,
                            previous: { changeMonth(-1) },
                            next: { changeMonth(1) },
                            pick: { showMonthPicker = true }
                        )

                        if groups.isEmpty {
                            EmptyLedgerState(
                                icon: "text.book.closed.fill",
                                title: searchText.isEmpty ? "这个月还没有账目" : "没有匹配的明细",
                                message: searchText.isEmpty ? "在下方描述一笔消费，AI 会替你整理入账。" : "换个关键词或清除筛选再试试。"
                            )
                            .padding(.horizontal, LedgerTheme.Space.l)
                        } else {
                            ForEach(groups, id: \.0) { day, items in
                                Section {
                                    ForEach(items) { item in
                                        SwipeToDeleteRow(
                                            accessibilityName: item.title,
                                            onTap: { editingTransaction = item },
                                            onDelete: { deleteTransaction(item) }
                                        ) {
                                            TransactionRow(item: item, category: categoryMap[item.categoryID])
                                        }
                                        .id(item.id)
                                    }
                                } header: {
                                    DayHeader(day: day, items: items)
                                }
                            }
                        }
                    }
                    .padding(.bottom, 12)
                }
                .scrollDismissesKeyboard(.immediately)
                .simultaneousGesture(
                    DragGesture(minimumDistance: 4)
                        .onChanged { _ in
                            NotificationCenter.default.post(name: .ledgerDidBeginScrolling, object: nil)
                            dismissKeyboard()
                        }
                )
                .onScrollPhaseChange { _, phase in
                    guard phase != .idle else { return }
                    NotificationCenter.default.post(name: .ledgerDidBeginScrolling, object: nil)
                    dismissKeyboard()
                }
                .simultaneousGesture(TapGesture().onEnded(dismissKeyboard))
                .background(LedgerTheme.ColorToken.page)
                .refreshable { try? await Task.sleep(for: .milliseconds(280)) }
                .onChange(of: scrollTarget) { _, value in
                    guard let value else { return }
                    withAnimation(LedgerTheme.ease) { proxy.scrollTo(value, anchor: .center) }
                }
            }
            .navigationTitle("账舟")
            .navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(LedgerTheme.ColorToken.header, for: .navigationBar)
            .toolbarBackground(.visible, for: .navigationBar)
            .searchable(text: $searchText, prompt: "搜索标题、商户或备注")
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Menu {
                        Button("全部收支") { filterKind = nil }
                        ForEach(TransactionKind.allCases) { kind in
                            Button(kind.title) { filterKind = kind }
                        }
                        Divider()
                        Button {
                            dismissKeyboard()
                            showConversationHistory = true
                        } label: {
                            Label("对话记录", systemImage: "bubble.left.and.text.bubble.right")
                        }
                    } label: {
                        Image(systemName: filterKind == nil ? "line.3.horizontal.decrease.circle" : "line.3.horizontal.decrease.circle.fill")
                    }
                    .accessibilityLabel("筛选明细")
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button { showNewTransaction = true } label: { Image(systemName: "plus") }
                        .accessibilityLabel("手动记账")
                }
            }
            .safeAreaInset(edge: .bottom, spacing: 0) {
                ComposerPanel { id in scrollTarget = id }
                    .padding(.horizontal, LedgerTheme.Space.m)
                    .padding(.bottom, LedgerTheme.Space.s)
            }
            .sheet(isPresented: $showMonthPicker) {
                MonthPicker(selectedMonth: $selectedMonth)
                    .presentationDetents([.medium])
            }
            .sheet(isPresented: $showNewTransaction) {
                TransactionEditorView(transaction: nil)
            }
            .sheet(isPresented: $showConversationHistory) {
                ConversationHistoryView()
            }
            .sheet(item: $editingTransaction) { item in
                TransactionEditorView(transaction: item)
            }
            .alert("本地账本出错", isPresented: Binding(
                get: { environment.bootstrapError != nil },
                set: { if !$0 { environment.bootstrapError = nil } }
            )) {
                Button("知道了", role: .cancel) {}
            } message: {
                Text(environment.bootstrapError ?? "未知错误")
            }
            .alert("无法删除明细", isPresented: Binding(
                get: { deleteError != nil },
                set: { if !$0 { deleteError = nil } }
            )) {
                Button("知道了", role: .cancel) {}
            } message: {
                Text(deleteError ?? "未知错误")
            }
        }
    }

    private func changeMonth(_ offset: Int) {
        if let date = Calendar.current.date(byAdding: .month, value: offset, to: selectedMonth) {
            withAnimation(LedgerTheme.ease) { selectedMonth = date }
        }
    }

    private func matchesSearch(_ item: LedgerTransaction) -> Bool {
        guard !searchText.isEmpty else { return true }
        let haystack = [item.title, item.merchant, item.note, categoryMap[item.categoryID]?.name]
            .compactMap { $0 }.joined(separator: " ")
        return haystack.localizedCaseInsensitiveContains(searchText)
    }

    private func dismissKeyboard() {
        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
    }

    private func deleteTransaction(_ item: LedgerTransaction) {
        do {
            try environment.repository.delete(id: item.id)
        } catch {
            deleteError = error.localizedDescription
        }
    }
}

private struct LedgerMonthHeader: View {
    let selectedMonth: Date
    let summary: LedgerSummary
    let previous: () -> Void
    let next: () -> Void
    let pick: () -> Void

    var body: some View {
        VStack(spacing: LedgerTheme.Space.xl) {
            HStack(alignment: .bottom, spacing: LedgerTheme.Space.l) {
                Button(action: previous) { Image(systemName: "chevron.left") }
                    .accessibilityLabel("上个月")
                Button(action: pick) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(selectedMonth.formatted(.dateTime.year().locale(Locale(identifier: "zh_CN"))))
                            .font(.caption).foregroundStyle(.secondary)
                        HStack(spacing: 5) {
                            Text(selectedMonth.formatted(.dateTime.month(.twoDigits).locale(Locale(identifier: "zh_CN"))))
                                .font(.system(size: 33, weight: .bold, design: .rounded))
                            Image(systemName: "chevron.down").font(.caption.bold())
                        }
                    }
                }
                .buttonStyle(.plain)
                Spacer()
                VStack(alignment: .trailing, spacing: 3) {
                    Text("本月支出").font(.caption).foregroundStyle(.secondary)
                    Text(MoneyCodec.formatted(minor: summary.expenseMinor))
                        .font(.system(size: 28, weight: .bold, design: .rounded)).monospacedDigit()
                }
                Button(action: next) { Image(systemName: "chevron.right") }
                    .accessibilityLabel("下个月")
            }

            HStack(spacing: 0) {
                SummaryCell(title: "收入", value: summary.incomeMinor, color: LedgerTheme.ColorToken.income)
                Divider().frame(height: 32)
                SummaryCell(title: "结余", value: summary.balanceMinor, color: .primary)
            }
            .padding(LedgerTheme.Space.l)
            .background(.background.opacity(0.76), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        }
        .padding(.horizontal, LedgerTheme.Space.l)
        .padding(.top, LedgerTheme.Space.m)
        .padding(.bottom, LedgerTheme.Space.l)
        .background(LedgerTheme.ColorToken.header)
    }
}

private struct SummaryCell: View {
    let title: String
    let value: Int64
    let color: Color
    var body: some View {
        VStack(spacing: 4) {
            Text(title).font(.caption).foregroundStyle(.secondary)
            Text(MoneyCodec.formatted(minor: abs(value)))
                .font(.headline).monospacedDigit().foregroundStyle(color)
        }.frame(maxWidth: .infinity)
    }
}

private struct DayHeader: View {
    let day: Date
    let items: [LedgerTransaction]
    var body: some View {
        let expense = items.filter { $0.kind == .expense }.reduce(0) { $0 + $1.amountMinor }
        let income = items.filter { $0.kind == .income }.reduce(0) { $0 + $1.amountMinor }
        HStack {
            Text(day.formatted(.dateTime.month(.twoDigits).day(.twoDigits).weekday(.wide).locale(Locale(identifier: "zh_CN"))))
            Spacer()
            if expense > 0 { Text("支出 \(MoneyCodec.formatted(minor: expense))") }
            if income > 0 { Text("收入 \(MoneyCodec.formatted(minor: income))") }
        }
        .font(.caption)
        .foregroundStyle(.secondary)
        .padding(.horizontal, LedgerTheme.Space.l)
        .padding(.vertical, 9)
        .background(.thinMaterial)
    }
}

private struct TransactionRow: View {
    let item: LedgerTransaction
    let category: LedgerCategory?
    var body: some View {
        HStack(spacing: LedgerTheme.Space.m) {
            CategoryBadge(category: category)
            VStack(alignment: .leading, spacing: 4) {
                Text(item.title).font(.body).lineLimit(1)
                HStack(spacing: 6) {
                    Text(category?.name ?? "已停用分类")
                    Text(item.occurredAt.formatted(.dateTime.hour().minute()))
                    if item.source == .ai { Image(systemName: "sparkles") }
                }
                .font(.caption).foregroundStyle(.secondary)
            }
            Spacer(minLength: 8)
            AmountLabel(minor: item.amountMinor, kind: item.kind)
        }
        .padding(.horizontal, LedgerTheme.Space.l)
        .frame(minHeight: 68)
        .background(LedgerTheme.ColorToken.card)
        .overlay(alignment: .bottom) {
            Divider().padding(.leading, 72)
        }
        .contentShape(Rectangle())
    }
}

private struct SwipeToDeleteRow<Content: View>: View {
    private let revealWidth: CGFloat = 84
    let accessibilityName: String
    let onTap: () -> Void
    let onDelete: () -> Void
    @ViewBuilder let content: Content

    @State private var settledOffset: CGFloat = 0
    @GestureState private var dragOffset: CGFloat = 0

    private var displayedOffset: CGFloat {
        min(0, max(-revealWidth, settledOffset + dragOffset))
    }

    var body: some View {
        ZStack(alignment: .trailing) {
            content
                .offset(x: displayedOffset)
                .contentShape(Rectangle())
                .simultaneousGesture(
                    DragGesture(minimumDistance: 12)
                        .updating($dragOffset) { value, state, _ in
                            guard abs(value.translation.width) > abs(value.translation.height) else { return }
                            state = value.translation.width
                        }
                        .onEnded { value in
                            guard abs(value.translation.width) > abs(value.translation.height) else { return }
                            let projected = settledOffset + value.predictedEndTranslation.width
                            withAnimation(LedgerTheme.ease) {
                                settledOffset = projected < -revealWidth * 0.45 ? -revealWidth : 0
                            }
                        }
                        .exclusively(before:
                            TapGesture().onEnded {
                                if settledOffset < 0 {
                                    withAnimation(LedgerTheme.ease) { settledOffset = 0 }
                                } else {
                                    onTap()
                                }
                            }
                        )
                )
                .accessibilityElement(children: .combine)
                .accessibilityAddTraits(.isButton)
                .accessibilityAction(named: "打开明细", onTap)

            if displayedOffset < -1 {
                Button(role: .destructive) {
                    onDelete()
                } label: {
                    VStack(spacing: 4) {
                        Image(systemName: "trash.fill")
                        Text("删除").font(.caption.bold())
                    }
                    .frame(width: revealWidth)
                    .frame(maxHeight: .infinity)
                    .foregroundStyle(.white)
                    .background(Color.red)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("删除明细：\(accessibilityName)")
            }
        }
        .clipped()
    }
}

private struct MonthPicker: View {
    @Environment(\.dismiss) private var dismiss
    @Binding var selectedMonth: Date
    @State private var draft: Date

    init(selectedMonth: Binding<Date>) {
        _selectedMonth = selectedMonth
        _draft = State(initialValue: selectedMonth.wrappedValue)
    }

    var body: some View {
        NavigationStack {
            DatePicker("选择月份", selection: $draft, displayedComponents: .date)
                .datePickerStyle(.graphical)
                .padding()
                .navigationTitle("选择年月")
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("完成") {
                            selectedMonth = MonthWindow.containing(draft).start
                            dismiss()
                        }
                    }
                }
        }
    }
}

private struct ConversationHistoryView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(AppEnvironment.self) private var environment
    @Query(sort: [SortDescriptor(\ConversationRecord.createdAt, order: .reverse)]) private var records: [ConversationRecord]

    @State private var recordToDelete: ConversationRecord?
    @State private var errorMessage: String?

    private var dayGroups: [(Date, [ConversationRecord])] {
        let grouped = Dictionary(grouping: records) { Calendar.current.startOfDay(for: $0.createdAt) }
        return grouped.keys.sorted(by: >).map { day in
            (day, grouped[day, default: []].sorted { $0.createdAt > $1.createdAt })
        }
    }

    var body: some View {
        NavigationStack {
            Group {
                if records.isEmpty {
                    EmptyLedgerState(
                        icon: "bubble.left.and.text.bubble.right.fill",
                        title: "还没有对话记录",
                        message: environment.settings.retainOriginalInput
                            ? "之后的 AI 录入和查询会按月、按天保存在这里。"
                            : "先在“设置 → AI 记账”中打开“保留原始自然语言”。"
                    )
                    .padding(.horizontal, LedgerTheme.Space.l)
                } else {
                    List {
                        ForEach(dayGroups, id: \.0) { day, dayRecords in
                            Section {
                                ForEach(dayRecords) { record in
                                    NavigationLink {
                                        ConversationRecordDetailView(record: record)
                                    } label: {
                                        ConversationRecordRow(record: record)
                                    }
                                    .buttonStyle(.plain)
                                        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                                            Button("删除", role: .destructive) { recordToDelete = record }
                                        }
                                }
                            } header: {
                                Text(day.formatted(.dateTime.year().month().day().weekday(.wide).locale(Locale(identifier: "zh_CN"))))
                            }
                        }
                    }
                    .listStyle(.insetGrouped)
                }
            }
            .navigationTitle("对话记录")
            .navigationBarTitleDisplayMode(.inline)
            .task {
                do {
                    try environment.repository.backfillConversationRecords()
                } catch {
                    errorMessage = error.localizedDescription
                }
            }
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { dismiss() }
                }
            }
            .confirmationDialog(
                "删除这条对话记录？",
                isPresented: Binding(
                    get: { recordToDelete != nil },
                    set: { if !$0 { recordToDelete = nil } }
                ),
                titleVisibility: .visible
            ) {
                Button("仅删除对话记录", role: .destructive) { deleteSelected(includeTransactions: false) }
                if let count = recordToDelete?.transactionIDs.count, count > 0 {
                    Button("同时删除生成的 \(count) 笔明细", role: .destructive) {
                        deleteSelected(includeTransactions: true)
                    }
                }
                Button("取消", role: .cancel) { recordToDelete = nil }
            } message: {
                if let count = recordToDelete?.transactionIDs.count, count > 0 {
                    Text("这次对话新增了 \(count) 笔明细，你可以选择是否一并删除。")
                } else {
                    Text("这次对话没有新增明细。")
                }
            }
            .alert("无法删除", isPresented: Binding(
                get: { errorMessage != nil },
                set: { if !$0 { errorMessage = nil } }
            )) {
                Button("知道了", role: .cancel) {}
            } message: {
                Text(errorMessage ?? "未知错误")
            }
        }
    }

    private func deleteSelected(includeTransactions: Bool) {
        guard let recordToDelete else { return }
        do {
            try environment.repository.deleteConversation(id: recordToDelete.id, deleteTransactions: includeTransactions)
            self.recordToDelete = nil
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}

private struct ConversationRecordDetailView: View {
    @Environment(AppEnvironment.self) private var environment

    let record: ConversationRecord

    @State private var effectivePrompt: String?
    @State private var rawAPIResponse: String?
    @State private var hasDebugPayload = false
    @State private var copied = false
    @State private var errorMessage: String?

    var body: some View {
        List {
            Section("我的原话") {
                SelectableText(record.originalInput)
            }

            Section {
                if hasDebugPayload, let effectivePrompt {
                    SelectableText(effectivePrompt)
                    if effectivePrompt != record.originalInput {
                        Text("为延续追问，发送给 AI 的文本包含了之前的上下文；上方“我的原话”始终只显示你本次实际输入的内容。")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                } else {
                    Text("这条记录创建时尚未保存调试信息，无法追溯实际发送文本。")
                        .foregroundStyle(.secondary)
                }
            } header: {
                Text("实际发送给 AI 的文本")
            }

            Section("处理结果") {
                LabeledContent("状态", value: record.outcome.title)
                LabeledContent("时间", value: record.createdAt.formatted(date: .abbreviated, time: .standard))
                LabeledContent("生成明细", value: "\(record.transactionIDs.count) 笔")
                if !record.assistantMessage.isEmpty {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("应用提示").font(.caption).foregroundStyle(.secondary)
                        SelectableText(record.assistantMessage)
                    }
                }
            }

            Section {
                if let rawAPIResponse, !rawAPIResponse.isEmpty {
                    Text(rawAPIResponse)
                        .font(.system(.caption, design: .monospaced))
                        .textSelection(.enabled)
                    Button {
                        UIPasteboard.general.string = rawAPIResponse
                        copied = true
                    } label: {
                        Label(copied ? "已复制" : "复制原始返回", systemImage: copied ? "checkmark" : "doc.on.doc")
                    }
                } else if hasDebugPayload {
                    Text("这次请求没有可显示的 API 原始返回：可能未产生响应，或已在设置中清除。")
                        .foregroundStyle(.secondary)
                } else {
                    Text("这条记录创建时尚未启用 API 原始响应保存，历史内容无法追溯。")
                        .foregroundStyle(.secondary)
                }
            } header: {
                Text("API 原始返回")
            } footer: {
                Text("这里显示服务端返回的原始响应，仅保存在本机，用于排查解析与分类问题。")
            }

            Section("调试标识") {
                Text(record.id.uuidString)
                    .font(.system(.caption, design: .monospaced))
                    .textSelection(.enabled)
            }
        }
        .navigationTitle("对话详情")
        .navigationBarTitleDisplayMode(.inline)
        .task(id: record.id) { loadDebugPayload() }
        .alert("无法读取调试信息", isPresented: Binding(
            get: { errorMessage != nil },
            set: { if !$0 { errorMessage = nil } }
        )) {
            Button("知道了", role: .cancel) {}
        } message: {
            Text(errorMessage ?? "未知错误")
        }
    }

    private func loadDebugPayload() {
        do {
            guard let payload = try environment.repository.conversationDebugPayload(id: record.id) else {
                hasDebugPayload = false
                return
            }
            effectivePrompt = payload.effectivePrompt
            rawAPIResponse = payload.rawAPIResponse
            hasDebugPayload = true
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}

private struct SelectableText: View {
    let value: String

    init(_ value: String) {
        self.value = value
    }

    var body: some View {
        Text(value)
            .frame(maxWidth: .infinity, alignment: .leading)
            .textSelection(.enabled)
    }
}

private struct ConversationRecordRow: View {
    let record: ConversationRecord

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                Text(record.originalInput)
                    .font(.body.weight(.medium))
                    .foregroundStyle(.primary)
                Spacer(minLength: 10)
                Text(record.createdAt.formatted(.dateTime.hour().minute()))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            if !record.assistantMessage.isEmpty {
                Text(record.assistantMessage)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .lineLimit(3)
            }
            HStack(spacing: 10) {
                Label(record.outcome.title, systemImage: outcomeIcon)
                if !record.transactionIDs.isEmpty {
                    Label("生成 \(record.transactionIDs.count) 笔明细", systemImage: "list.bullet.rectangle")
                }
            }
            .font(.caption)
            .foregroundStyle(LedgerTheme.ColorToken.brand)
        }
        .padding(.vertical, 4)
        .accessibilityElement(children: .combine)
    }

    private var outcomeIcon: String {
        switch record.outcome {
        case .completed: "checkmark.circle.fill"
        case .pending: "hourglass"
        case .clarified: "questionmark.bubble.fill"
        case .noAction: "text.bubble.fill"
        case .failed: "exclamationmark.triangle.fill"
        }
    }
}
