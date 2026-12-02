import Foundation

extension SpaceData {
    func todayTodos(at date: Date, calendar: Calendar = .current) -> [Todo] {
        orderedTodos.filter { todo in
            guard todo.completedAt == nil else { return false }
            guard let due = todo.dueDate else { return true }
            return calendar.startOfDay(for: due) <= calendar.startOfDay(for: date)
        }
    }

    var orderedTodos: [Todo] {
        todos.sorted { lhs, rhs in
            if (lhs.completedAt == nil) != (rhs.completedAt == nil) {
                return lhs.completedAt == nil
            }
            let lhsDue = lhs.dueDate ?? .distantFuture
            let rhsDue = rhs.dueDate ?? .distantFuture
            return lhsDue == rhsDue ? lhs.createdAt < rhs.createdAt : lhsDue < rhsDue
        }
    }

    func upcomingCountdowns(at date: Date, calendar: Calendar = .current) -> [Countdown] {
        let start = calendar.startOfDay(for: date)
        return countdowns.filter { $0.targetDate >= start }.sorted { $0.targetDate < $1.targetDate }
    }

    var ledgerBalanceCents: Int64 {
        transactions.reduce(openingBalanceCents ?? 0) { balance, entry in
            entry.kind == .income ? balance + entry.cents : balance - entry.cents
        }
    }

    func monthlyReport(for date: Date, calendar: Calendar = .current) -> MonthlyReport {
        let interval = calendar.dateInterval(of: .month, for: date)
        let records = transactions.filter { record in
            guard let interval else { return false }
            return record.date >= interval.start && record.date < interval.end
        }.sorted { $0.date > $1.date }

        var expenses: Int64 = 0
        var income: Int64 = 0
        var groups: [UUID?: Int64] = [:]
        for record in records {
            switch record.kind {
            case .expense:
                expenses += record.cents
                groups[record.categoryID, default: 0] += record.cents
            case .income:
                income += record.cents
            }
        }
        let names = Dictionary(uniqueKeysWithValues: categories.map { ($0.id, $0.name) })
        var categoryTotals: [CategoryTotal] = []
        for (categoryID, cents) in groups {
            let title = categoryID.flatMap { names[$0] } ?? "未分类"
            categoryTotals.append(CategoryTotal(id: categoryID, title: title, cents: cents))
        }
        categoryTotals.sort { left, right in
            if left.cents != right.cents { return left.cents > right.cents }
            return left.title < right.title
        }
        return MonthlyReport(
            records: records,
            expenseCents: expenses,
            incomeCents: income,
            budgetCents: monthlyBudgetCents,
            categoryTotals: categoryTotals
        )
    }
}

struct CategoryTotal: Identifiable, Sendable {
    let id: UUID?
    let title: String
    let cents: Int64
}

struct MonthlyReport: Sendable {
    let records: [LedgerEntry]
    let expenseCents: Int64
    let incomeCents: Int64
    let budgetCents: Int64?
    let categoryTotals: [CategoryTotal]

    var remainingCents: Int64? { budgetCents.map { $0 - expenseCents } }

    var budgetFraction: Double? {
        budgetCents.map { min(1, Double(expenseCents) / Double($0)) }
    }
}

extension Countdown {
    func daysRemaining(at date: Date, calendar: Calendar = .current) -> Int {
        calendar.dateComponents(
            [.day],
            from: calendar.startOfDay(for: date),
            to: calendar.startOfDay(for: targetDate)
        ).day ?? 0
    }
}

enum Money {
    static let maximumCents: Int64 = 100_000_000_000

    static func parse(_ input: String, locale: Locale = .current, allowsZero: Bool = false) -> Int64? {
        let input = input.trimmingCharacters(in: .whitespacesAndNewlines)
        let separator = locale.decimalSeparator ?? "."
        let decimal = separator != "." && !input.contains(".") ? separator : "."
        let parts = input.components(separatedBy: decimal)
        guard (1...2).contains(parts.count),
              !parts[0].isEmpty,
              parts.allSatisfy({ $0.utf8.allSatisfy { (48...57).contains($0) } }),
              let whole = Int64(parts[0]),
              whole <= maximumCents / 100 else { return nil }
        let fraction = parts.count == 2 ? parts[1] : ""
        guard fraction.count <= 2 else { return nil }
        let subunits = Int64(fraction) ?? 0
        let cents = whole * 100 + (fraction.count == 1 ? subunits * 10 : subunits)
        let minimum: Int64 = allowsZero ? 0 : 1
        return (minimum...maximumCents).contains(cents) ? cents : nil
    }

    static func display(_ cents: Int64) -> String {
        (Decimal(cents) / 100).formatted(.currency(code: "CNY").locale(Locale(identifier: "zh_CN")))
    }

    static func input(_ cents: Int64, locale: Locale = .current) -> String {
        let separator = locale.decimalSeparator ?? "."
        let remainder = cents % 100
        return "\(cents / 100)\(separator)\(remainder < 10 ? "0" : "")\(remainder)"
    }
}

extension SpaceData {
    func widgetDashboards(starting now: Date, calendar: Calendar = .current) -> [WidgetDashboard] {
        let today = calendar.startOfDay(for: now)
        let unfinished = orderedTodos.filter { $0.completedAt == nil }
        let countdowns = upcomingCountdowns(at: today, calendar: calendar)
        var months: [Date: MonthlyReport] = [:]
        return (0..<7).compactMap { offset in
            guard let day = calendar.date(byAdding: .day, value: offset, to: today),
                  let month = calendar.dateInterval(of: .month, for: day)?.start else { return nil }
            if months[month] == nil { months[month] = monthlyReport(for: day, calendar: calendar) }
            let budget = months[month]?.dailyBudget(on: day, calendar: calendar)
            let count = unfinished.lazy.filter { item in
                item.dueDate.map { calendar.startOfDay(for: $0) <= day } ?? true
            }.count
            let task = unfinished.first { item in item.dueDate.map { calendar.startOfDay(for: $0) >= day } ?? false }
            let event = countdowns.first { calendar.startOfDay(for: $0.targetDate) >= day }
            let deadline: WidgetDashboard.Deadline?
            if let task, let due = task.dueDate,
               event.map({ due <= $0.targetDate }) ?? true {
                deadline = .init(title: task.title, date: due, destination: .tasks)
            } else {
                deadline = event.map { .init(title: $0.title, date: $0.targetDate, destination: .countdowns) }
            }
            return WidgetDashboard(day: day, taskCount: count, deadline: deadline,
                                   budgetBalance: budget.map { $0.remaining - $0.overage })
        }
    }
}
