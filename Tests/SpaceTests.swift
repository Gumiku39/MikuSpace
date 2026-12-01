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
        XCTAssertEqual(report.remainingCents, -300)
        XCTAssertEqual(report.budgetFraction, 1)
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
}
