import Foundation
import Observation
import UIKit

private actor SpacePersistence {
    let file: SnapshotFile

    init(directory: URL) {
        file = SnapshotFile(directory: directory)
    }

    func load() throws -> Snapshot? { try file.load() }
    func recoveryPoint() throws -> Snapshot? { try file.recoveryPoint() }
    func publishWidget(from data: SpaceData) { SpaceWidgetBridge.publish(data) }
    func save(_ data: SpaceData, photos: [FootprintPhoto], removesPhoto: Bool) throws {
        try file.save(data, photos: photos)
        if removesPhoto { file.pruneFootprintPhotos(keeping: data) }
    }

    func readFootprintPhoto(_ id: UUID) throws -> Data { try file.readPhoto(id) }

    func backup(_ data: SpaceData) throws -> Data { try file.backup(data: data).encoded() }

    func restore(_ incoming: Snapshot, current: SpaceData?) throws -> SpaceData {
        try file.restore(incoming, replacing: current)
    }
}

@MainActor
@Observable
final class SpaceStore {
    private(set) var data = SpaceData.fresh()
    private(set) var hasLoaded = false
    private(set) var loadFailed = false
    private(set) var isWriting = false
    var message: String?

    @ObservationIgnored private let persistence: SpacePersistence
    @ObservationIgnored let notifications = SpaceNotifications()

    init(directory: URL) {
        persistence = SpacePersistence(directory: directory)
    }

    func load() async {
        guard !hasLoaded else { return }
        do {
            if let snapshot = try await persistence.load() {
                data = snapshot.data
            }
            notifications.update(from: data)
            await refreshWidget()
        } catch {
            loadFailed = true
            message = "无法读取数据。你可以在设置中导入备份恢复。"
        }
        hasLoaded = true
    }

    @discardableResult
    func change(footprintPhotos: [FootprintPhoto] = [], _ mutation: (inout SpaceData) throws -> Void) async -> Bool {
        guard hasLoaded, !loadFailed, !isWriting else { return false }
        isWriting = true
        defer { isWriting = false }
        var candidate = data
        do {
            try mutation(&candidate)
            let removesPhoto = candidate.footprints != data.footprints
                && !data.footprintPhotoIDs.isSubset(of: candidate.footprintPhotoIDs)
            try await persistence.save(candidate, photos: footprintPhotos, removesPhoto: removesPhoto)
            let remindersChanged = candidate.todos != data.todos || candidate.countdowns != data.countdowns
                || candidate.subscriptions != data.subscriptions
            let widgetChanged = candidate.todos != data.todos || candidate.countdowns != data.countdowns
                || candidate.transactions != data.transactions || candidate.monthlyBudgetCents != data.monthlyBudgetCents
            data = candidate
            if remindersChanged { notifications.update(from: candidate) }
            if widgetChanged { await refreshWidget() }
            return true
        } catch {
            report(error)
            return false
        }
    }

    @discardableResult
    func restore(_ snapshot: Snapshot) async -> Bool {
        guard hasLoaded, !isWriting else { return false }
        isWriting = true
        defer { isWriting = false }
        do {
            data = try await persistence.restore(snapshot, current: loadFailed ? nil : data)
            loadFailed = false
            notifications.update(from: data)
            await refreshWidget()
            return true
        } catch {
            report(error)
            return false
        }
    }

    func refreshWidget() async {
        await persistence.publishWidget(from: data)
    }

    func report(_ error: Error) {
        message = error.localizedDescription
    }

    func exportBackup() async throws -> Data {
        guard hasLoaded, !loadFailed, !isWriting else { throw SpaceError.invalidRecords }
        return try await persistence.backup(data)
    }

    func readFootprintPhoto(_ id: UUID) async throws -> Data {
        try await persistence.readFootprintPhoto(id)
    }

    func recoveryPoint() async throws -> Snapshot? {
        try await persistence.recoveryPoint()
    }

    func toggle(_ todo: Todo) async {
        let saved = await change { data in
            guard let index = data.todos.firstIndex(where: { $0.id == todo.id }) else { return }
            data.todos[index].completedAt = data.todos[index].completedAt == nil ? .now : nil
        }
        if saved { UISelectionFeedbackGenerator().selectionChanged() }
    }

    func postpone(_ todo: Todo) async {
        let calendar = Calendar.current
        guard let tomorrow = calendar.date(byAdding: .day, value: 1, to: .now) else { return }
        await change { data in
            guard let index = data.todos.firstIndex(where: { $0.id == todo.id }) else { return }
            let newDate = calendar.startOfDay(for: tomorrow)
            data.todos[index].dueDate = newDate
            if let reminder = data.todos[index].reminderAt {
                let clock = calendar.dateComponents([.hour, .minute], from: reminder)
                if let originalDue = todo.dueDate {
                    let offset = calendar.dateComponents(
                        [.day], from: calendar.startOfDay(for: originalDue),
                        to: calendar.startOfDay(for: reminder)
                    ).day ?? 0
                    let shifted = calendar.date(byAdding: .day, value: offset, to: newDate) ?? newDate
                    let withTime = calendar.date(
                        bySettingHour: clock.hour ?? 9, minute: clock.minute ?? 0, second: 0, of: shifted
                    )
                    data.todos[index].reminderAt = withTime.flatMap { $0 > .now ? $0 : nil }
                } else {
                    data.todos[index].reminderAt = calendar.date(
                        bySettingHour: clock.hour ?? 9, minute: clock.minute ?? 0, second: 0, of: newDate
                    )
                }
            }
        }
    }
}
