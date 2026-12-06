import Foundation

struct DailyBudget {
    let target: Int64
    let spent: Int64
    var remaining: Int64 { max(0, target - spent) }
    var overage: Int64 { max(0, spent - target) }
}

extension MonthlyReport {
    func dailyBudget(on day: Date, calendar: Calendar = .current) -> DailyBudget? {
        guard let budget = budgetCents,
              let month = calendar.dateInterval(of: .month, for: day) else { return nil }
        let start = calendar.startOfDay(for: day)
        let days = calendar.dateComponents([.day], from: start, to: month.end).day ?? 1
        var available = budget
        var spentToday: Int64 = 0
        for entry in records {
            let isToday = calendar.isDate(entry.date, inSameDayAs: day)
            guard entry.date < start || isToday else { continue }
            switch entry.kind {
            case .income: available += entry.cents
            case .expense where isToday: spentToday += entry.cents
            case .expense: available -= entry.cents
            }
        }
        let target = max(0, available) / Int64(max(1, days))
        return DailyBudget(target: target, spent: spentToday)
    }
}
