import SwiftUI
import SwiftData

struct TransactionEditorView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(AppEnvironment.self) private var environment
    @Query(sort: [SortDescriptor(\LedgerCategory.sortOrder)]) private var categories: [LedgerCategory]

    let transaction: LedgerTransaction?
    @State private var kind: TransactionKind
    @State private var amount: String
    @State private var categoryID: UUID?
    @State private var title: String
    @State private var merchant: String
    @State private var note: String
    @State private var occurredAt: Date
    @State private var errorMessage: String?
    @State private var showDeleteConfirm = false

    init(transaction: LedgerTransaction?) {
        self.transaction = transaction
        _kind = State(initialValue: transaction?.kind ?? .expense)
        _amount = State(initialValue: transaction.map { MoneyCodec.decimalString(minor: $0.amountMinor) } ?? "")
        _categoryID = State(initialValue: transaction?.categoryID)
        _title = State(initialValue: transaction?.title ?? "")
        _merchant = State(initialValue: transaction?.merchant ?? "")
        _note = State(initialValue: transaction?.note ?? "")
        _occurredAt = State(initialValue: transaction?.occurredAt ?? .now)
    }

    private var availableCategories: [LedgerCategory] { categories.filter { $0.kind == kind && $0.isEnabled } }

    var body: some View {
        NavigationStack {
            Form {
                Picker("类型", selection: $kind) {
                    ForEach(TransactionKind.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
                .onChange(of: kind) { _, _ in categoryID = availableCategories.first?.id }

                Section("账目") {
                    EditorFieldRow(title: "金额") {
                        TextField("0.00", text: $amount)
                            .keyboardType(.decimalPad)
                            .multilineTextAlignment(.trailing)
                    }
                    EditorFieldRow(title: "分类") {
                        Picker("", selection: $categoryID) {
                            Text("请选择").tag(nil as UUID?)
                            ForEach(availableCategories) { category in
                                Label(category.name, systemImage: category.symbolName).tag(category.id as UUID?)
                            }
                        }
                        .labelsHidden()
                        .tint(LedgerTheme.ColorToken.brand)
                    }
                    EditorFieldRow(title: "标题") {
                        TextField("例如：午饭", text: $title)
                            .multilineTextAlignment(.trailing)
                    }
                    EditorFieldRow(title: "商户") {
                        TextField("可选", text: $merchant)
                            .multilineTextAlignment(.trailing)
                    }
                    DatePicker("时间", selection: $occurredAt)
                }
                Section("备注") {
                    TextField("补充说明（可选）", text: $note, axis: .vertical).lineLimit(2...5)
                }
                if transaction != nil {
                    Section {
                        Button("删除这笔账", role: .destructive) { showDeleteConfirm = true }
                    }
                }
            }
            .scrollDismissesKeyboard(.interactively)
            .navigationTitle(transaction == nil ? "手动记账" : "编辑明细")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("保存", action: save).fontWeight(.semibold) }
            }
            .alert("无法保存", isPresented: Binding(get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })) {
                Button("知道了", role: .cancel) {}
            } message: { Text(errorMessage ?? "未知错误") }
            .confirmationDialog("删除后可从 AI 成功卡撤销吗？手动删除不可撤销。", isPresented: $showDeleteConfirm, titleVisibility: .visible) {
                Button("删除", role: .destructive) { delete() }
                Button("取消", role: .cancel) {}
            }
        }
        .onAppear {
            if categoryID == nil { categoryID = availableCategories.first?.id }
        }
    }

    private func save() {
        do {
            let minor = try MoneyCodec.minorUnits(from: amount)
            guard let categoryID else { throw LedgerRepositoryError.categoryUnavailable }
            let cleanTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !cleanTitle.isEmpty else { throw AgentValidationError.missingField("标题") }
            let draft = TransactionDraft(
                id: transaction?.id ?? UUID(), kind: kind, amountMinor: minor, occurredAt: occurredAt,
                categoryID: categoryID, title: cleanTitle,
                merchant: merchant.nilIfBlank, note: note.nilIfBlank, source: transaction?.source ?? .manual,
                originalInput: transaction?.originalInput,
                aiConfidence: transaction?.aiConfidence,
                clientRequestID: transaction?.clientRequestID
            )
            if let transaction { _ = try environment.repository.update(id: transaction.id, with: draft) }
            else { _ = try environment.repository.insert([draft], requestID: nil) }
            dismiss()
        } catch { errorMessage = error.localizedDescription }
    }

    private func delete() {
        do {
            if let transaction { try environment.repository.delete(id: transaction.id) }
            dismiss()
        } catch { errorMessage = error.localizedDescription }
    }
}

private struct EditorFieldRow<Content: View>: View {
    let title: String
    let content: () -> Content

    init(title: String, @ViewBuilder content: @escaping () -> Content) {
        self.title = title
        self.content = content
    }

    var body: some View {
        HStack(spacing: LedgerTheme.Space.m) {
            Text(title)
                .foregroundStyle(.primary)
                .frame(width: 54, alignment: .leading)
            Spacer(minLength: LedgerTheme.Space.m)
            content()
                .frame(maxWidth: .infinity, alignment: .trailing)
        }
    }
}

private extension String {
    var nilIfBlank: String? {
        let value = trimmingCharacters(in: .whitespacesAndNewlines)
        return value.isEmpty ? nil : value
    }
}
