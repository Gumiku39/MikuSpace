import Foundation

struct SpaceReminder: Equatable, Sendable {
    var id: String
    var title: String
    var body: String
    var date: Date

    static let prefix = "mikuspace."
    static let limit = 60
}

extension SpaceData {
    func plannedReminders(after now: Date, calendar: Calendar = .current) -> [SpaceReminder] {
        let tasks = todos.compactMap { todo -> SpaceReminder? in
            guard todo.completedAt == nil, let date = todo.reminderAt, date > now else { return nil }
            return SpaceReminder(
                id: SpaceReminder.prefix + "todo." + todo.id.uuidString,
                title: todo.title, body: "待办提醒", date: date
            )
        }
        let events = countdowns.compactMap { event -> SpaceReminder? in
            guard let date = event.reminderAt, date > now else { return nil }
            return SpaceReminder(
                id: SpaceReminder.prefix + "countdown." + event.id.uuidString,
                title: event.title, body: "重要事项提醒", date: date
            )
        }
        let renewals = (subscriptions ?? []).flatMap { $0.reminders(after: now, calendar: calendar) }
        return Array((tasks + events + renewals).sorted { lhs, rhs in
            lhs.date == rhs.date ? lhs.id < rhs.id : lhs.date < rhs.date
        }.prefix(SpaceReminder.limit))
    }
}
