import Foundation
import UserNotifications
import os

@MainActor
final class SpaceNotifications {
    private let center = UNUserNotificationCenter.current()
    private let logger = Logger(subsystem: "com.gugumiku.mikuspace", category: "notifications")
    private var updateTask: Task<Void, Never>?

    func allowsAlerts() async -> Bool {
        let settings = await center.notificationSettings()
        return switch settings.authorizationStatus {
        case .authorized, .provisional, .ephemeral: true
        default: false
        }
    }

    func requestIfNeeded() async -> Bool {
        let settings = await center.notificationSettings()
        guard settings.authorizationStatus == .notDetermined else {
            return await allowsAlerts()
        }
        do {
            return try await center.requestAuthorization(options: [.alert, .sound])
        } catch {
            logger.error("Could not request notification permission: \(error.localizedDescription, privacy: .public)")
            return false
        }
    }

    func update(from data: SpaceData) {
        let previous = updateTask
        previous?.cancel()
        updateTask = Task { [weak self] in
            await previous?.value
            guard let self, !Task.isCancelled, await self.allowsAlerts() else { return }

            let planned = data.plannedReminders(after: .now)
            let pending = await self.center.pendingNotificationRequests()
            guard !Task.isCancelled else { return }
            let desiredIDs = Set(planned.map(\.id))
            let existing = pending.filter { $0.identifier.hasPrefix(SpaceReminder.prefix) }
            self.center.removePendingNotificationRequests(
                withIdentifiers: existing.map(\.identifier).filter { !desiredIDs.contains($0) }
            )
            let existingByID = Dictionary(uniqueKeysWithValues: existing.map { ($0.identifier, $0) })
            for reminder in planned {
                guard !Task.isCancelled else { return }
                let date = Calendar.current.dateComponents(
                    [.year, .month, .day, .hour, .minute, .second], from: reminder.date
                )
                if let old = existingByID[reminder.id],
                   old.content.title == reminder.title,
                   old.content.body == reminder.body,
                   (old.trigger as? UNCalendarNotificationTrigger)?.dateComponents == date {
                    continue
                }
                let content = UNMutableNotificationContent()
                content.title = reminder.title
                content.body = reminder.body
                content.sound = .default
                let trigger = UNCalendarNotificationTrigger(dateMatching: date, repeats: false)
                do {
                    try await self.center.add(UNNotificationRequest(
                        identifier: reminder.id, content: content, trigger: trigger
                    ))
                } catch {
                    self.logger.error("Could not schedule a reminder: \(error.localizedDescription, privacy: .public)")
                }
            }
        }
    }
}
