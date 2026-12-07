import XCTest
@testable import MikuCore

final class SpaceTests: XCTestCase {
    private let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        return calendar
    }()

    func testMoneyHasExactCentsAndRejectsInvalidInput() {
        XCTAssertEqual(Money.parse(" 12.30 "), 1230)
        XCTAssertEqual(Money.parse("1,5", locale: Locale(identifier: "fr_FR")), 150)
        for input in ["0", "-2", "3.001", "1e9", "NaN", "1000000000.01"] {
            XCTAssertNil(Money.parse(input), input)
        }
    }

    func testCountdownUsesCalendarDays() {
        let midnight = Date(timeIntervalSince1970: 1_728_000)
        let event = Countdown(title: "交作业", targetDate: midnight)
        XCTAssertEqual(event.daysRemaining(at: midnight.addingTimeInterval(-1), calendar: calendar), 1)
        XCTAssertEqual(event.daysRemaining(at: midnight.addingTimeInterval(300), calendar: calendar), 0)
    }

    func testTodayIncludesLateAndUnscheduledButSkipsCompletedAndFuture() {
        let now = Date(timeIntervalSince1970: 1_728_000)
        var state = SpaceData()
        state.todos = [
            Todo(title: "未排期"), Todo(title: "过期", dueDate: now.addingTimeInterval(-86_400)),
            Todo(title: "未来", dueDate: now.addingTimeInterval(86_400)),
            Todo(title: "已完成", completedAt: now)
        ]
        XCTAssertEqual(state.todayTodos(at: now, calendar: calendar).map(\.title), ["过期", "未排期"])
    }

    func testDeletingEventKeepsLinkedTodo() {
        var state = SpaceData()
        let event = Countdown(title: "考试")
        state.countdowns = [event]
        state.todos = [Todo(title: "复习", eventID: event.id)]
        state.removeCountdown(event.id)
        XCTAssertNil(state.todos.first?.eventID)
        XCTAssertEqual(state.todos.count, 1)
    }

    func testValidationRejectsDanglingIDsAndDuplicateCountdowns() {
        var state = SpaceData()
        state.todos = [Todo(title: "无效关联", eventID: UUID())]
        XCTAssertThrowsError(try state.validate())
        state.todos = []
        let event = Countdown(title: "考试")
        state.countdowns = [event, event]
        XCTAssertThrowsError(try state.validate())
    }

    func testUnsupportedAndTruncatedBackups() {
        XCTAssertThrowsError(try Snapshot.decode(Data(#"{"version":99}"#.utf8))) {
            XCTAssertEqual($0 as? SpaceError, .unsupportedVersion(99))
        }
        XCTAssertThrowsError(try Snapshot.decode(Data(#"{"version":1"#.utf8)))
    }

    func testAtomicRestoreKeepsRecoveryPoint() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = SnapshotFile(directory: directory)
        var old = SpaceData()
        old.todos.append(Todo(title: "原有待办"))
        try file.save(old)
        let incoming = SpaceData()
        try file.restore(Snapshot(data: incoming), replacing: old)
        XCTAssertEqual(try file.load()?.data, incoming)
        XCTAssertEqual(try file.recoveryPoint()?.data, old)
        var broken = incoming
        broken.todos.append(Todo(title: ""))
        XCTAssertThrowsError(try file.restore(Snapshot(data: broken), replacing: incoming))
        XCTAssertEqual(try file.load()?.data, incoming)
    }

    func testReminderQueueUsesEarliestFutureIncompleteItems() {
        let now = Date()
        var state = SpaceData()
        state.todos = (1...80).map { n in
            Todo(title: String(n), reminderAt: now.addingTimeInterval(Double(n)))
        }.reversed().map { $0 }
        state.todos.append(Todo(title: "已完成", reminderAt: now.addingTimeInterval(0.5), completedAt: now))
        let queue = state.plannedReminders(after: now)
        XCTAssertEqual(queue.count, 60)
        XCTAssertEqual(queue.first?.title, "1")
        XCTAssertEqual(queue.last?.title, "60")
    }

    func testVersionOneKeepsNonLedgerRecordsAndMigratesBothLocalFiles() throws {
        // Frozen document in the shipping 1.0 format, independent of the current encoder.
        let original = #"""
        {"version":1,"savedAt":100,"data":{
          "homeLayout":{"order":["countdowns","todos","spending"],"hidden":["spending"]},
          "todos":[{"id":"00000000-0000-4000-8000-000000000001","title":"交报告","notes":"打印两份","createdAt":10,"completedAt":30,"eventID":"00000000-0000-4000-8000-000000000002"}],
          "countdowns":[{"id":"00000000-0000-4000-8000-000000000002","title":"期末考试","notes":"带学生证","targetDate":300}],
          "transactions":[{"id":"00000000-0000-4000-8000-000000000003","kind":"expense","cents":1250,"categoryID":"00000000-0000-4000-8000-000000000004","channel":"wechat","date":20,"note":"午饭"}],
          "categories":[{"id":"00000000-0000-4000-8000-000000000004","kind":"expense","name":"食堂"}],
          "monthlyBudgetCents":150000}}
        """#
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let file = SnapshotFile(directory: directory)
        let originalBytes = Data(original.utf8)
        try originalBytes.write(to: file.dataURL)
        try originalBytes.write(to: file.recoveryURL)

        let updated = try XCTUnwrap(file.load())
        XCTAssertEqual(updated.version, Snapshot.currentVersion)
        XCTAssertEqual(updated.data.todos.first?.title, "交报告")
        XCTAssertNotNil(updated.data.todos.first?.completedAt)
        XCTAssertEqual(updated.data.todos.first?.eventID, updated.data.countdowns.first?.id)
        XCTAssertEqual(updated.data.homeLayout?.visible, [.countdowns, .todos, .footprints])

        for url in [file.dataURL, file.recoveryURL] {
            let migrated = try Data(contentsOf: url)
            let contents = try XCTUnwrap(JSONSerialization.jsonObject(with: migrated) as? [String: Any])
            let records = try XCTUnwrap(contents["data"] as? [String: Any])
            for key in ["transactions", "categories", "monthlyBudgetCents", "merchantCategories"] {
                XCTAssertNil(records[key])
            }
            XCTAssertEqual(try Snapshot.decode(migrated), updated)
        }

        var next = updated.data
        next.homeLayout?.hidden.insert(.footprints)
        next.todos.append(Todo(title: "新待办"))
        try file.save(next)
        XCTAssertEqual(try file.load()?.data, next)
        XCTAssertEqual(try file.load()?.data.homeLayout?.visible, [.countdowns, .todos])
    }


    func testMonthlySubscriptionKeepsEndOfMonthAnchorAndRecordsOnlyOnce() throws {
        let jan = calendar.date(from: DateComponents(year: 2028, month: 1, day: 31))!
        let feb = calendar.date(from: DateComponents(year: 2028, month: 2, day: 29))!
        let mar = calendar.date(from: DateComponents(year: 2028, month: 3, day: 31))!
        let item = Subscription(name: "测试订阅", cents: 2_099, firstRenewal: jan)
        XCTAssertEqual(item.upcoming(on: feb, calendar: calendar), feb)
        XCTAssertEqual(item.upcoming(on: feb.addingTimeInterval(86_400), calendar: calendar), mar)
        let reminders = item.reminders(after: jan, calendar: calendar)
        XCTAssertEqual(calendar.dateComponents([.month, .day, .hour], from: reminders.first!.date),
                       DateComponents(month: 2, day: 26, hour: 9))
        var data = SpaceData()
        data.saveSubscription(item)
        try data.recordRenewal(for: item.id, due: feb, now: feb, calendar: calendar)
        XCTAssertThrowsError(try data.recordRenewal(for: item.id, due: feb,
                                                    now: feb, calendar: calendar))
        XCTAssertEqual(data.subscriptions?.first?.upcoming(on: feb, calendar: calendar), mar)
        let restored = try Snapshot.decode(Snapshot(data: data).encoded())
        XCTAssertEqual(restored.data.subscriptions, data.subscriptions)
    }

    func testWidgetDashboardProjectsTomorrow() {
        let today = calendar.date(from: DateComponents(year: 2026, month: 8, day: 10))!
        let tomorrow = calendar.date(byAdding: .day, value: 1, to: today)!
        var data = SpaceData()
        data.todos = [Todo(title: "今天要做"), Todo(title: "明天提交", dueDate: tomorrow)]
        data.countdowns = [Countdown(title: "今天的截止事项", targetDate: today)]
        let entries = data.widgetDashboards(starting: today, calendar: calendar)
        XCTAssertEqual(entries.count, 7)
        XCTAssertEqual(entries[0].taskCount, 1)
        XCTAssertEqual(entries[0].deadline?.destination, .countdowns)
        XCTAssertEqual(entries[1].taskCount, 2)
        XCTAssertEqual(entries[1].deadline?.title, "明天提交")
    }

    func testFootprintMarkersStaySeparateAndGrowAsMapZoomsOut() throws {
        let morning = Date(timeIntervalSince1970: 1_780_000_000)
        let first = Footprint(latitude: 35.9, longitude: 120.2, savedAt: morning)
        let second = Footprint(latitude: 35.9, longitude: 120.2, savedAt: morning.addingTimeInterval(3600),
                               color: FootprintColor(red: 255, green: 100, blue: 48))
        var data = SpaceData()
        data.addFootprint(first)
        data.addFootprint(second)
        let decoded = try Snapshot.decode(Snapshot(data: data).encoded())
        XCTAssertEqual(decoded.data.footprints, [first, second])
        XCTAssertNil(decoded.data.footprints?.first?.color)
        XCTAssertEqual(Footprint.markerDiameter(metersPerPoint: 2), 12)
        XCTAssertGreaterThan(Footprint.markerDiameter(metersPerPoint: 40), 12)
        XCTAssertLessThan(Footprint.markerDiameter(metersPerPoint: 40), 16)
        XCTAssertEqual(Footprint.markerDiameter(metersPerPoint: 20_000), 16)
        data.addFootprint(Footprint(latitude: 95, longitude: 120.2))
        XCTAssertThrowsError(try Snapshot(data: data).encoded())
    }

    func testFootprintPhotoSurvivesBackupAndRemovalWhenRecoveryReferencesIt() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let local = SnapshotFile(directory: directory.appendingPathComponent("local"))
        let other = SnapshotFile(directory: directory.appendingPathComponent("other"))
        let photo = FootprintPhoto(data: Data([0xFF, 0xD8, 0xFF, 0xD9]))
        let point = Footprint(latitude: 35.9, longitude: 120.2, note: "海边", photoID: photo.id)
        var data = SpaceData()
        data.addFootprint(point)
        try local.save(data, photos: [photo])
        XCTAssertNil(try local.load()?.footprintPhotos)
        XCTAssertThrowsError(try SnapshotFile.readBackup(local.dataURL))
        let exported = try Snapshot.decode(local.backup(data: data).encoded())
        let restored = try other.restore(exported, replacing: nil)
        let restoredID = try XCTUnwrap(restored.footprints?.first?.photoID)
        XCTAssertEqual(restored.footprints?.first?.id, point.id)
        XCTAssertEqual(restored.footprints?.first?.note, "海边")
        XCTAssertEqual(try other.readPhoto(restoredID), photo.data)

        let blank = SpaceData()
        try local.restore(Snapshot(data: blank), replacing: data)
        XCTAssertEqual(try local.readPhoto(photo.id), photo.data)
        XCTAssertEqual(try local.recoveryPoint()?.footprintPhotos?[photo.id], photo.data)
        try local.restore(Snapshot(data: blank), replacing: blank)
        XCTAssertThrowsError(try local.readPhoto(photo.id))
    }

    func testFootprintAllowsFourPhotosAndRestoresTheirOrder() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let local = SnapshotFile(directory: directory.appendingPathComponent("local"))
        let other = SnapshotFile(directory: directory.appendingPathComponent("other"))
        let photos = (1...4).map { FootprintPhoto(data: Data([0xFF, 0xD8, 0xFF, UInt8($0), 0xD9])) }
        let original = Footprint(latitude: 35.9, longitude: 120.2, note: "海边", photoID: photos[0].id,
                                 color: FootprintColor(red: 25, green: 150, blue: 200))
        var data = SpaceData()
        data.addFootprint(original)
        try local.save(data, photos: [photos[0]])

        data = try XCTUnwrap(local.load()).data
        XCTAssertEqual(data.footprints?.first?.photoIDs, [photos[0].id])
        try data.editFootprint(original.id) { $0.photoIDs.append(contentsOf: photos.dropFirst().map(\.id)) }
        var relocated = try XCTUnwrap(data.footprints?.first)
        relocated.latitude = 36.0
        relocated.longitude = 120.1
        try data.moveFootprint(original.id, latitude: 36.0, longitude: 120.1)
        XCTAssertEqual(data.footprints?.first, relocated)
        try local.save(data, photos: Array(photos.dropFirst()))
        let exported = try Snapshot.decode(local.backup(data: data).encoded())
        let restored = try other.restore(exported, replacing: nil)
        let restoredIDs = try XCTUnwrap(restored.footprints?.first?.photoIDs)
        XCTAssertEqual(try restoredIDs.map { try other.readPhoto($0) }, photos.map(\.data))

        try data.editFootprint(original.id) { $0.photoIDs.append(UUID()) }
        XCTAssertThrowsError(try local.save(data))
        XCTAssertEqual(try local.load()?.data.footprints?.first?.photoIDs, photos.map(\.id))
    }
}
