import Foundation

struct Todo: Codable, Equatable, Identifiable, Sendable {
    var id = UUID()
    var title = ""
    var notes = ""
    var dueDate: Date? = nil
    var reminderAt: Date? = nil
    var eventID: UUID? = nil
    var completedAt: Date? = nil
    var createdAt = Date()
}

struct Countdown: Codable, Equatable, Identifiable, Sendable {
    var id = UUID()
    var title = ""
    var notes = ""
    var targetDate = Date()
    var reminderAt: Date? = nil
}

enum TransactionKind: String, Codable, CaseIterable, Identifiable, Sendable {
    case expense, income

    var id: Self { self }
    var title: String { self == .expense ? "支出" : "收入" }
}

enum PaymentChannel: String, Codable, CaseIterable, Identifiable, Sendable {
    case wechat, alipay, card, cash, other

    var id: Self { self }

    var title: String {
        switch self {
        case .wechat: "微信"
        case .alipay: "支付宝"
        case .card: "银行卡"
        case .cash: "现金"
        case .other: "其他"
        }
    }
}

struct SpendingCategory: Codable, Equatable, Identifiable, Sendable {
    var id = UUID()
    var name: String
    var kind: TransactionKind
}

struct LedgerEntry: Codable, Equatable, Identifiable, Sendable {
    var id = UUID()
    var kind = TransactionKind.expense
    var cents: Int64 = 0
    var categoryID: UUID? = nil
    var channel = PaymentChannel.wechat
    var date = Date()
    var note = ""
    var receiptKey: String? = nil
    var sourceMerchant: String? = nil
}

enum HomeModule: String, Codable, Identifiable, CaseIterable, Sendable {
    case todos, countdowns, spending

    var id: Self { self }

    var title: String {
        switch self {
        case .todos: "今日待办"
        case .countdowns: "重要倒计时"
        case .spending: "本月消费"
        }
    }
}

struct HomeLayout: Codable, Equatable, Sendable {
    var order = HomeModule.allCases
    var hidden: Set<HomeModule> = []

    var visible: [HomeModule] { order.filter { !hidden.contains($0) } }
}

struct SpaceData: Codable, Equatable, Sendable {
    var homeLayout: HomeLayout? = nil
    var todos: [Todo] = []
    var countdowns: [Countdown] = []
    var transactions: [LedgerEntry] = []
    var categories: [SpendingCategory] = []
    var monthlyBudgetCents: Int64? = nil
    var openingBalanceCents: Int64? = nil
    var merchantCategories: [String: MerchantCategoryPreference]? = nil
    var subscriptions: [Subscription]? = nil
    var footprints: [Footprint]? = nil

    static func fresh() -> Self {
        var data = Self()
        data.categories =
            ["餐饮", "交通", "网购", "学习", "娱乐", "生活", "订阅", "其他"]
            .map { SpendingCategory(name: $0, kind: .expense) }
            + ["生活费", "兼职", "其他"]
            .map { SpendingCategory(name: $0, kind: .income) }
        return data
    }
}

extension Array where Element: Identifiable {
    mutating func upsert(_ element: Element) {
        if let index = firstIndex(where: { $0.id == element.id }) {
            self[index] = element
        } else {
            append(element)
        }
    }
}
