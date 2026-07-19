import Foundation
import SwiftData

struct CategorySeed: Sendable {
    let id: UUID
    let kind: TransactionKind
    let name: String
    let symbol: String
    let color: String
    let aliases: [String]
}

enum CategoryCatalog {
    static let defaults: [CategorySeed] = {
        let expenses: [(String, String, String, [String])] = [
            ("餐饮", "fork.knife", "F4A51C", ["吃饭", "午饭", "晚饭", "早餐", "饮料"]),
            ("购物", "bag.fill", "FF7A59", ["买东西", "网购"]),
            ("日用", "basket.fill", "D99B3D", ["生活用品"]),
            ("交通", "car.fill", "4A90E2", ["打车", "地铁", "公交"]),
            ("蔬菜水果", "carrot.fill", "62A86B", ["水果", "蔬菜", "苹果"]),
            ("零食", "popcorn.fill", "F0B44D", ["小吃"]),
            ("运动", "figure.run", "24A8A0", ["健身"]),
            ("娱乐", "gamecontroller.fill", "AF72C9", ["电影", "游戏"]),
            ("通讯", "iphone", "3B82F6", ["话费", "流量"]),
            ("服饰", "tshirt.fill", "E879A9", ["衣服", "鞋"]),
            ("美容", "sparkles", "E56B9F", ["护肤", "美发"]),
            ("住房", "house.fill", "8B6F5A", ["房租", "房贷"]),
            ("居家", "sofa.fill", "B58A5A", ["家具"]),
            ("孩子", "figure.and.child.holdinghands", "56A7D8", ["子女"]),
            ("长辈", "figure.2.and.child.holdinghands", "9C7BD1", ["父母"]),
            ("社交", "person.2.fill", "E26D5C", ["聚会", "请客"]),
            ("旅行", "airplane", "2EA7A0", ["旅游", "酒店"]),
            ("烟酒", "wineglass.fill", "C7923E", ["香烟", "酒"]),
            ("数码", "cable.connector", "5B68C9", ["电子产品", "手机", "电脑"]),
            ("汽车", "steeringwheel", "4D6472", ["加油", "停车"]),
            ("医疗", "cross.case.fill", "E15353", ["看病", "买药"]),
            ("书籍", "books.vertical.fill", "5F78B8", ["买书"]),
            ("学习", "graduationcap.fill", "6478C8", ["课程", "培训"]),
            ("宠物", "pawprint.fill", "A4744A", ["猫", "狗"]),
            ("礼金", "envelope.fill", "D75E71", ["红包", "份子钱"]),
            ("礼物", "gift.fill", "EF765F", ["送礼"]),
            ("办公", "briefcase.fill", "65758B", ["办公用品"]),
            ("维修", "wrench.and.screwdriver.fill", "7F8790", ["修理"]),
            ("捐赠", "heart.fill", "E75C77", ["公益"]),
            ("彩票", "ticket.fill", "E0A528", ["抽奖"]),
            ("亲友", "person.3.fill", "8A72B5", ["家人", "朋友"]),
            ("快递", "shippingbox.fill", "A67C52", ["运费", "邮费"])
        ]
        let incomes: [(String, String, String, [String])] = [
            ("工资", "banknote.fill", "2D9D78", ["薪资", "发薪"]),
            ("兼职", "clock.badge.checkmark.fill", "38A887", ["副业"]),
            ("理财", "chart.line.uptrend.xyaxis", "3C9A67", ["利息", "收益"]),
            ("礼金", "envelope.open.fill", "50A184", ["红包"]),
            ("其他", "plus.circle.fill", "5B9B78", [])
        ]

        var seeds: [CategorySeed] = []
        for (index, item) in expenses.enumerated() {
            seeds.append(CategorySeed(
                id: stableUUID(index + 1), kind: .expense, name: item.0,
                symbol: item.1, color: item.2, aliases: item.3
            ))
        }
        for (index, item) in incomes.enumerated() {
            seeds.append(CategorySeed(
                id: stableUUID(101 + index), kind: .income, name: item.0,
                symbol: item.1, color: item.2, aliases: item.3
            ))
        }
        return seeds
    }()

    private static func stableUUID(_ value: Int) -> UUID {
        UUID(uuidString: String(format: "A1F10000-0000-4000-8000-%012d", value))!
    }

    @MainActor
    static func seedIfNeeded(in context: ModelContext) throws {
        let existing = try context.fetch(FetchDescriptor<LedgerCategory>())
        let existingIDs = Set(existing.map(\.id))
        for (index, seed) in defaults.enumerated() where !existingIDs.contains(seed.id) {
            context.insert(LedgerCategory(
                id: seed.id,
                kind: seed.kind,
                name: seed.name,
                symbolName: seed.symbol,
                colorHex: seed.color,
                isDefault: true,
                sortOrder: index,
                aliases: seed.aliases
            ))
        }
        if context.hasChanges { try context.save() }
    }
}
