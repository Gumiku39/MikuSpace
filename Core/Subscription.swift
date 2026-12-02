import Foundation

enum BillingCycle: String, Codable, CaseIterable, Identifiable, Sendable {
    case monthly, yearly

    var id: Self { self }
    var title: String { self == .monthly ? "每月" : "每年" }
    var months: Int { self == .monthly ? 1 : 12 }
}

struct Subscription: Codable, Equatable, Identifiable, Sendable {
    var id = UUID()
    var name = ""
    var cents: Int64 = 0
    var cycle: BillingCycle = .monthly
    var firstRenewal = Date()
    var noticeDays = 3
    var lastRecordedRenewal: Date?

    func upcoming(on day: Date, calendar: Calendar = .current) -> Date {
        let offset = cycleOffset(on: day, calendar: calendar)
        let due = renewal(monthsFromStart: offset, calendar: calendar)
        if due < calendar.startOfDay(for: day)
            || (lastRecordedRenewal.map { calendar.startOfDay(for: $0) >= due } ?? false) {
            return renewal(monthsFromStart: offset + cycle.months, calendar: calendar)
        }
        return due
    }

    func unrecordedRenewal(on day: Date, calendar: Calendar = .current) -> Date? {
        let start = calendar.startOfDay(for: day)
        let offset = cycleOffset(on: day, calendar: calendar)
        let possible = renewal(monthsFromStart: offset, calendar: calendar)
        let lastOffset = possible <= start ? offset : offset - cycle.months
        guard lastOffset >= 0 else { return nil }
        let due = renewal(monthsFromStart: lastOffset, calendar: calendar)
        if let lastRecordedRenewal, calendar.startOfDay(for: lastRecordedRenewal) >= due { return nil }
        return due
    }

    func reminders(after now: Date, calendar: Calendar) -> [SpaceReminder] {
        guard noticeDays > 0 else { return [] }
        let firstUpcoming = upcoming(on: now, calendar: calendar)
        let offset = cycleOffset(on: firstUpcoming, calendar: calendar)
        return (0..<(cycle == .monthly ? 12 : 4)).compactMap { index in
            let due = renewal(monthsFromStart: offset + index * cycle.months, calendar: calendar)
            if let lastRecordedRenewal, calendar.startOfDay(for: lastRecordedRenewal) >= due { return nil }
            guard let noticeDay = calendar.date(byAdding: .day, value: -noticeDays, to: due),
                  let notice = calendar.date(bySettingHour: 9, minute: 0, second: 0, of: noticeDay),
                  notice > now else { return nil }
            return SpaceReminder(
                id: SpaceReminder.prefix + "subscription." + id.uuidString + "." + due.formatted(.iso8601.year().month().day()),
                title: "\(name) 即将续费",
                body: "\(due.formatted(date: .abbreviated, time: .omitted)) · \(Money.display(cents))",
                date: notice
            )
        }
    }

    private func cycleOffset(on date: Date, calendar: Calendar) -> Int {
        guard let start = calendar.dateInterval(of: .month, for: firstRenewal)?.start,
              let end = calendar.dateInterval(of: .month, for: date)?.start else { return 0 }
        let distance = calendar.dateComponents([.month], from: start, to: end).month ?? 0
        return max(0, distance / cycle.months * cycle.months)
    }

    private func renewal(monthsFromStart offset: Int, calendar: Calendar) -> Date {
        guard let start = calendar.dateInterval(of: .month, for: firstRenewal)?.start,
              let month = calendar.date(byAdding: .month, value: offset, to: start),
              let days = calendar.range(of: .day, in: .month, for: month),
              let date = calendar.date(byAdding: .day,
                  value: min(calendar.component(.day, from: firstRenewal), days.count) - 1, to: month) else {
            return calendar.startOfDay(for: firstRenewal)
        }
        return date
    }
}

extension SpaceData {
    mutating func saveSubscription(_ subscription: Subscription) {
        var items = subscriptions ?? []
        items.upsert(subscription)
        subscriptions = items
    }

    mutating func recordRenewal(
        for id: UUID, due: Date, paidOn: Date, cents: Int64,
        now: Date = .now, calendar: Calendar = .current
    ) throws {
        guard let subscription = subscriptions?.first(where: { $0.id == id }),
              let expected = subscription.unrecordedRenewal(on: now, calendar: calendar),
              expected == due else { throw SpaceError.renewalAlreadyRecorded }
        guard paidOn <= now, (1...Money.maximumCents).contains(cents) else { throw SpaceError.invalidRecords }
        let category = categories.first { $0.kind == .expense && $0.name == "订阅" }
        transactions.append(LedgerEntry(
            cents: cents, categoryID: category?.id, channel: .other, date: paidOn, note: subscription.name
        ))
        var updated = subscription
        updated.lastRecordedRenewal = due
        saveSubscription(updated)
    }
}
