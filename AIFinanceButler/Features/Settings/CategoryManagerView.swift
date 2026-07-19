import SwiftUI
import SwiftData

struct CategoryManagerView: View {
    @Environment(AppEnvironment.self) private var environment
    @Query(sort: [SortDescriptor(\LedgerCategory.sortOrder), SortDescriptor(\LedgerCategory.name)]) private var categories: [LedgerCategory]
    let kind: TransactionKind
    @State private var editing: LedgerCategory?
    @State private var showNew = false
    @State private var message: String?

    private var filtered: [LedgerCategory] { categories.filter { $0.kind == kind } }

    var body: some View {
        List {
            ForEach(filtered) { category in
                Button { editing = category } label: {
                    HStack(spacing: LedgerTheme.Space.m) {
                        CategoryBadge(category: category)
                        VStack(alignment: .leading, spacing: 3) {
                            Text(category.name).foregroundStyle(.primary)
                            Text(category.isDefault ? "默认分类" : "自定义分类").font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Toggle("启用", isOn: Binding(
                            get: { category.isEnabled },
                            set: { value in
                                category.isEnabled = value
                                do { try environment.repository.save(category) }
                                catch { message = error.localizedDescription }
                            }
                        )).labelsHidden()
                    }
                }.buttonStyle(.plain)
            }
        }
        .navigationTitle("\(kind.title)分类")
        .toolbar { ToolbarItem(placement: .topBarTrailing) { Button { showNew = true } label: { Image(systemName: "plus") } } }
        .sheet(isPresented: $showNew) { CategoryEditorView(kind: kind, category: nil) }
        .sheet(item: $editing) { category in CategoryEditorView(kind: kind, category: category) }
        .alert("无法保存", isPresented: Binding(get: { message != nil }, set: { if !$0 { message = nil } })) {
            Button("知道了", role: .cancel) {}
        } message: { Text(message ?? "") }
    }
}

private struct CategoryEditorView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(AppEnvironment.self) private var environment
    let kind: TransactionKind
    let category: LedgerCategory?
    @State private var name: String
    @State private var symbolName: String
    @State private var colorHex: String
    @State private var aliases: String
    @State private var message: String?

    private let symbols = ["fork.knife", "bag.fill", "car.fill", "house.fill", "heart.fill", "gift.fill", "book.fill", "pawprint.fill", "figure.run", "sparkles", "banknote.fill", "briefcase.fill"]
    private let colors = ["F4A51C", "FF7A59", "2D9D78", "4A90E2", "AF72C9", "E15353", "8B6F5A", "65758B"]

    init(kind: TransactionKind, category: LedgerCategory?) {
        self.kind = kind
        self.category = category
        _name = State(initialValue: category?.name ?? "")
        _symbolName = State(initialValue: category?.symbolName ?? (kind == .expense ? "tag.fill" : "banknote.fill"))
        _colorHex = State(initialValue: category?.colorHex ?? "F4A51C")
        _aliases = State(initialValue: category?.aliases.joined(separator: "、") ?? "")
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("名称") {
                    TextField("分类名称", text: $name)
                    TextField("AI 别名，用顿号分隔", text: $aliases)
                }
                Section("图标") {
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: 6)) {
                        ForEach(symbols, id: \.self) { symbol in
                            Button { symbolName = symbol } label: {
                                Image(systemName: symbol)
                                    .frame(width: 42, height: 42)
                                    .background(symbolName == symbol ? LedgerTheme.ColorToken.brandSoft : Color.clear, in: Circle())
                            }.buttonStyle(.plain)
                        }
                    }
                }
                Section("颜色") {
                    HStack {
                        ForEach(colors, id: \.self) { value in
                            Button { colorHex = value } label: {
                                Circle().fill(Color(hex: value)).frame(width: 30, height: 30)
                                    .overlay { if colorHex == value { Image(systemName: "checkmark").font(.caption.bold()).foregroundStyle(.white) } }
                            }.buttonStyle(.plain)
                        }
                    }
                }
            }
            .navigationTitle(category == nil ? "新建分类" : "编辑分类")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("保存", action: save) }
            }
            .alert("无法保存", isPresented: Binding(get: { message != nil }, set: { if !$0 { message = nil } })) { Button("知道了", role: .cancel) {} } message: { Text(message ?? "") }
        }
    }

    private func save() {
        let clean = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { message = "请输入分类名称"; return }
        do {
            let item = category ?? LedgerCategory(kind: kind, name: clean, symbolName: symbolName, colorHex: colorHex, sortOrder: 1000 + Int.random(in: 0..<1000))
            item.name = clean
            item.symbolName = symbolName
            item.colorHex = colorHex
            item.aliases = aliases.split(separator: "、").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
            try environment.repository.save(item)
            dismiss()
        } catch { message = error.localizedDescription }
    }
}
