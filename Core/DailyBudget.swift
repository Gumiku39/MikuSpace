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
        var before: Int64 = 0
        var today: Int64 = 0
        for entry in records where entry.kind == .expense {
            if entry.date < start { before += entry.cents }
            else if calendar.isDate(entry.date, inSameDayAs: day) { today += entry.cents }
        }
        return DailyBudget(target: max(0, budget - before) / Int64(max(1, days)), spent: today)
    }
}
