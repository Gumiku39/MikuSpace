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

    func testReportSeparatesIncomeAndMonthBoundary() throws {
        let month = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 12, day: 1)))
        var state = SpaceData.fresh()
        let category = try XCTUnwrap(state.categories.first)
        state.monthlyBudgetCents = 1000
        state.transactions = [
            LedgerEntry(cents: 1300, categoryID: category.id, date: month),
            LedgerEntry(kind: .income, cents: 500, date: month),
            LedgerEntry(cents: 75, date: month.addingTimeInterval(-1))
        ]
        let report = state.monthlyReport(for: month, calendar: calendar)
        XCTAssertEqual(report.expenseCents, 1300)
        XCTAssertEqual(report.incomeCents, 500)
        XCTAssertEqual(report.remainingCents, 200)
        XCTAssertEqual(try XCTUnwrap(report.budgetFraction), 1300.0 / 1500.0, accuracy: 0.000001)
        XCTAssertEqual(report.categoryTotals.first?.cents, 1300)
        XCTAssertThrowsError(try state.removeCategory(category.id))
    }

    func testValidationRejectsDanglingIDsAndDuplicateCategories() {
        var state = SpaceData.fresh()
        state.todos = [Todo(title: "无效关联", eventID: UUID())]
        XCTAssertThrowsError(try state.validate())
        state.todos = []
        state.categories.append(SpendingCategory(name: " 餐饮 ", kind: .expense))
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
        var old = SpaceData.fresh()
        old.todos.append(Todo(title: "原有待办"))
        try file.save(old)
        let incoming = SpaceData.fresh()
        try file.restore(Snapshot(data: incoming), replacing: old)
        XCTAssertEqual(try file.load()?.data, incoming)
        XCTAssertEqual(try file.recoveryPoint()?.data, old)
        var broken = incoming
        broken.monthlyBudgetCents = -1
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

    func testDailyBudgetIncludesTodayAndRebalancesTomorrow() throws {
        let today = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 4, day: 29)))
        var state = SpaceData.fresh()
        state.monthlyBudgetCents = 20001
        state.transactions = [LedgerEntry(cents: 10000, date: today.addingTimeInterval(-86400)),
                              LedgerEntry(cents: 1800, date: today)]
        let daily = try XCTUnwrap(state.monthlyReport(for: today, calendar: calendar).dailyBudget(on: today, calendar: calendar))
        XCTAssertEqual(daily.target, 5000)
        XCTAssertEqual(daily.remaining, 3200)
        let tomorrow = today.addingTimeInterval(86400)
        XCTAssertEqual(state.monthlyReport(for: tomorrow, calendar: calendar).dailyBudget(on: tomorrow, calendar: calendar)?.target, 8201)
    }

    func testReceiptExtractsPaymentAndFlagsAmbiguity() {
        let receipt = Receipt(text: "微信支付\n支付成功\n￥12.80\n收款方：学校食堂\n交易单号：123456789001")
        XCTAssertEqual(receipt.cents, 1280)
        XCTAssertEqual(receipt.merchant, "学校食堂")
        XCTAssertTrue(receipt.eligible)
        XCTAssertEqual(receipt.transactionID, "123456789001")
        XCTAssertNil(Receipt(text: "￥12.80\n￥6.50").cents)
        XCTAssertFalse(Receipt(text: "付款成功\n退款成功\n￥12.80").eligible)
    }

    func testDeepSeekReceiptUsesExactAmountAndOnlyMatchingCategories() throws {
        let category = SpendingCategory(name: "餐饮", kind: .expense)
        let json = """
            {"result":"expense","currency":"CNY","amount":"12.80","merchant":"学校食堂",
             "item":"午餐","channel":"wechat","paidAt":"2026-01-15 12:35:00",
             "transactionID":"123456789001","categoryID":"\(category.id.uuidString)"}
            """
        let receipt = try JSONDecoder().decode(DeepSeekReceipt.self, from: Data(json.utf8))
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let parsed = try XCTUnwrap(receipt.draft(categories: [category], key: "test", now: now))
        XCTAssertEqual(parsed.entry.cents, 1_280)
        XCTAssertEqual(parsed.entry.categoryID, category.id)
        XCTAssertEqual(parsed.entry.note, "学校食堂 · 午餐")
        XCTAssertEqual(receipt.reference, "wechat:123456789001")
        XCTAssertNil(parsed.warning)
        let wrongKind = SpendingCategory(id: category.id, name: "餐饮", kind: .income)
        XCTAssertNil(receipt.draft(categories: [wrongKind], key: "test", now: now)?.entry.categoryID)
    }

    func testDeepSeekReceiptLeavesAmbiguousAmountBlankAndRejectsOtherCurrencies() throws {
        let input = #"{"result":"expense","currency":"CNY","paidAt":"2026-02-30"}"#
        let receipt = try JSONDecoder().decode(DeepSeekReceipt.self, from: Data(input.utf8))
        let parsed = try XCTUnwrap(receipt.draft(categories: [], key: "test"))
        XCTAssertEqual(parsed.entry.cents, 0)
        XCTAssertNotNil(parsed.warning)
        let foreign = #"{"result":"expense","currency":"JPY","amount":"1200"}"#
        let foreignReceipt = try JSONDecoder().decode(DeepSeekReceipt.self, from: Data(foreign.utf8))
        XCTAssertNil(foreignReceipt.draft(categories: [], key: "test"))
    }

    func testReceiptBatchMatchesDailyTotalWithoutImportingIt() throws {
        let json = """
            {"reportedExpenseTotal":"60.00","transactions":[
              {"result":"expense","currency":"CNY","amount":"17.95","paidAt":"2026-09-12 19:27"},
              {"result":"expense","currency":"CNY","amount":"31.10","paidAt":"2026-09-12 18:26"},
              {"result":"expense","currency":"CNY","amount":"6.40","merchant":"服务商","paidAt":"2026-09-12 15:21"},
              {"result":"expense","currency":"CNY","amount":"2.30","paidAt":"2026-09-12 12:45"},
              {"result":"expense","currency":"CNY","amount":"2.25","merchant":"服务商","paidAt":"2026-09-12 10:18"}
            ]}
            """
        let batch = try JSONDecoder().decode(DeepSeekReceiptBatch.self, from: Data(json.utf8))
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let review = batch.review(imageKey: "image", categories: [], now: now, timeZone: calendar.timeZone)
        let entries = review.drafts.map(\.entry)
        XCTAssertTrue(review.isBatch)
        XCTAssertEqual(review.reportedExpenseCents, 6_000)
        XCTAssertEqual(review.recognizedExpenseCents, 6_000)
        XCTAssertEqual(entries.map(\.cents), [1_795, 3_110, 640, 230, 225])
        XCTAssertEqual(entries.compactMap(\.receiptKey), (1...5).map { "image:\($0)" })
        XCTAssertEqual(entries.map { calendar.component(.hour, from: $0.date) }, [19, 18, 15, 12, 10])
        XCTAssertEqual(entries.map { calendar.component(.day, from: $0.date) }, [12, 12, 12, 12, 12])
        XCTAssertEqual(review.skippedCount, 0)

        var data = SpaceData.fresh()
        try data.importReceiptEntries([entries[1]])
        XCTAssertThrowsError(try data.importReceiptEntries(entries))
        XCTAssertEqual(data.transactions, [entries[1]])
        let remaining = review.newDrafts(excluding: data.transactions).map(\.entry)
        try data.importReceiptEntries(remaining)
        XCTAssertEqual(data.transactions.count, 5)
        XCTAssertTrue(review.newDrafts(excluding: data.transactions).isEmpty)
    }

    func testReceiptBatchKeepsValidRowsAndFlagsMissingAmounts() throws {
        let json = """
            {"reportedExpenseTotal":"18.00","transactions":[
              {"result":"expense","currency":"CNY","paidAt":"2026-09-12"},
              {"result":"invalid","currency":"CNY","amount":"8.00"},
              {"result":"expense","currency":"CNY","amount":"10.00","categoryID":"invalid","paidAt":"2026-09-12"}
            ]}
            """
        let batch = try JSONDecoder().decode(DeepSeekReceiptBatch.self, from: Data(json.utf8))
        let review = batch.review(imageKey: "partial", categories: [], now: Date(timeIntervalSince1970: 1_800_000_000))
        XCTAssertEqual(review.recognizedExpenseCents, 1_000)
        XCTAssertEqual(review.skippedCount, 1)
        XCTAssertEqual(review.drafts.compactMap { $0.entry.receiptKey }, ["partial:1", "partial:3"])
        XCTAssertEqual(review.drafts.first?.entry.cents, 0)
        XCTAssertNotNil(review.drafts.first?.warning)
        XCTAssertNil(review.drafts.last?.entry.categoryID)
    }

    func testSingleReceiptRetainsLegacyImageKey() throws {
        let json = #"{"transactions":[{"result":"expense","currency":"CNY","amount":"8.50"}]}"#
        let batch = try JSONDecoder().decode(DeepSeekReceiptBatch.self, from: Data(json.utf8))
        let review = batch.review(imageKey: "old-image", categories: [])
        XCTAssertFalse(review.isBatch)
        XCTAssertEqual(review.drafts.first?.entry.receiptKey, "old-image")
        XCTAssertTrue(review.newDrafts(excluding: [LedgerEntry(cents: 850, receiptKey: "old-image")]).isEmpty)
    }

    func testVersionOneHistorySurvivesOpeningAndSavingInNewVersion() throws {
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
        try Data(original.utf8).write(to: directory.appendingPathComponent("space.json"))
        let file = SnapshotFile(directory: directory)
        let old = try XCTUnwrap(file.load()?.data)
        XCTAssertEqual(old.todos.first?.title, "交报告")
        XCTAssertNotNil(old.todos.first?.completedAt)
        XCTAssertEqual(old.todos.first?.eventID, old.countdowns.first?.id)
        XCTAssertEqual(old.transactions.first?.categoryID, old.categories.first?.id)
        XCTAssertEqual(old.transactions.first?.cents, 1250)
        XCTAssertNil(old.transactions.first?.receiptKey)
        XCTAssertEqual(old.monthlyBudgetCents, 150000)
        XCTAssertEqual(old.homeLayout?.visible, [.countdowns, .todos])
        var next = old
        next.transactions.append(LedgerEntry(cents: 860, note: "早饭", receiptKey: "new-receipt"))
        try file.save(next)
        XCTAssertEqual(try file.load()?.data, next)
    }


    func testRememberedMerchantCategoryOverridesPredictionForSameDirection() {
        var data = SpaceData.fresh()
        let life = data.categories.first { $0.name == "生活" }!.id
        let food = data.categories.first { $0.name == "餐饮" }!.id
        let predicted = LedgerEntry(cents: 1200, categoryID: life, sourceMerchant: " Campus　CAFE ")
        var corrected = predicted
        corrected.categoryID = food
        data.rememberMerchantCategory(for: corrected, replacing: predicted)
        let future = LedgerEntry(cents: 900, categoryID: life, sourceMerchant: "campus cafe")
        XCTAssertEqual(data.applyingMerchantCategory(to: future).categoryID, food)
        let income = LedgerEntry(kind: .income, cents: 900, sourceMerchant: "campus cafe")
        XCTAssertEqual(data.applyingMerchantCategory(to: income), income)

        var cleared = corrected
        cleared.categoryID = nil
        data.rememberMerchantCategory(for: cleared, replacing: corrected)
        XCTAssertNil(data.applyingMerchantCategory(to: future).categoryID)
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
        var data = SpaceData.fresh()
        data.saveSubscription(item)
        try data.recordRenewal(for: item.id, due: feb, paidOn: feb, cents: 1_999, now: feb, calendar: calendar)
        XCTAssertThrowsError(try data.recordRenewal(for: item.id, due: feb, paidOn: feb, cents: 1_999,
                                                    now: feb, calendar: calendar))
        XCTAssertEqual(data.transactions.map(\.cents), [1_999])
        XCTAssertEqual(data.subscriptions?.first?.upcoming(on: feb, calendar: calendar), mar)
        let restored = try Snapshot.decode(Snapshot(data: data).encoded())
        XCTAssertEqual(restored.data.subscriptions, data.subscriptions)
    }

    func testWidgetDashboardProjectsTomorrowAndMatchesLedgerBudget() {
        let today = calendar.date(from: DateComponents(year: 2026, month: 8, day: 10))!
        let tomorrow = calendar.date(byAdding: .day, value: 1, to: today)!
        var data = SpaceData.fresh()
        data.todos = [Todo(title: "今天要做"), Todo(title: "明天提交", dueDate: tomorrow)]
        data.countdowns = [Countdown(title: "今天的截止事项", targetDate: today)]
        data.monthlyBudgetCents = 22_000
        data.transactions = [LedgerEntry(cents: 200, date: today)]
        let entries = data.widgetDashboards(starting: today, calendar: calendar)
        XCTAssertEqual(entries.count, 7)
        XCTAssertEqual(entries[0].taskCount, 1)
        XCTAssertEqual(entries[0].deadline?.destination, .countdowns)
        XCTAssertEqual(entries[0].budgetBalance, 800)
        XCTAssertEqual(entries[1].taskCount, 2)
        XCTAssertEqual(entries[1].deadline?.title, "明天提交")
    }

    func testIncomeRecalculatesBudgetForItsMonth() throws {
        let day = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 12, day: 5)))
        let yesterday = day.addingTimeInterval(-86_400)
        let lastMonth = try XCTUnwrap(calendar.date(byAdding: .month, value: -1, to: day))
        var data = SpaceData.fresh()
        data.monthlyBudgetCents = 180_000
        data.transactions = [
            LedgerEntry(kind: .income, cents: 8000, date: lastMonth),
            LedgerEntry(cents: 33_726, date: yesterday)
        ]
        func check(_ remaining: Int64, _ daily: Int64) {
            let report = data.monthlyReport(for: day, calendar: calendar)
            XCTAssertEqual(report.expenseCents, 33_726)
            XCTAssertEqual(report.remainingCents, remaining)
            XCTAssertEqual(report.dailyBudget(on: day, calendar: calendar)?.remaining, daily)
        }
        check(146_274, 5417)
        data.transactions.append(LedgerEntry(kind: .income, cents: 7000, date: day))
        check(153_274, 5676)
        data.transactions.removeLast()
        check(146_274, 5417)
    }

    func testFootprintMarkersStaySeparateAndGrowAsMapZoomsOut() throws {
        let morning = Date(timeIntervalSince1970: 1_780_000_000)
        let first = Footprint(latitude: 35.9, longitude: 120.2, savedAt: morning)
        let second = Footprint(latitude: 35.9, longitude: 120.2, savedAt: morning.addingTimeInterval(3600),
                               color: FootprintColor(red: 255, green: 100, blue: 48))
        var data = SpaceData.fresh()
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
        var data = SpaceData.fresh()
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

        let blank = SpaceData.fresh()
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
        var data = SpaceData.fresh()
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
