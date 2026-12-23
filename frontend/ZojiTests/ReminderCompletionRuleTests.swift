import XCTest
@testable import Zoji

final class ReminderCompletionRuleTests: XCTestCase {
    private var calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Shanghai")!
        return calendar
    }()

    // MARK: Every N days counts from the day it was done

    func testIntervalCountsFromTheDayItWasDone() {
        let reminder = make(.intervalDays, 30, due: date(2026, 12, 10, 9))
        XCTAssertEqual(next(reminder, done: date(2026, 12, 22, 20)), date(2027, 1, 21, 9))
        XCTAssertEqual(next(reminder, done: date(2026, 12, 12, 20)), date(2027, 1, 11, 9))
        XCTAssertEqual(next(reminder, done: date(2026, 12, 8, 20)), date(2027, 1, 7, 9))
    }

    /// The day passed at midnight: done "today" skips yesterday, moved to
    /// "yesterday" brings today's back.
    func testDailyCareAfterMidnight() {
        let reminder = make(.intervalDays, 1, due: date(2026, 12, 22, 8))
        let now = date(2026, 12, 23, 0, 10)
        let today = ReminderCompletionRule.complete(reminder, at: now, calendar: calendar).reminder
        XCTAssertEqual(today.dueAt, date(2026, 12, 24, 8))
        XCTAssertTrue(today.isCompletionLocked(at: date(2026, 12, 23, 9), calendar: calendar))

        let yesterday = ReminderCompletionRule.completionTime(on: date(2026, 12, 22), now: now, calendar: calendar)
        let moved = ReminderCompletionRule.complete(reminder, at: yesterday, calendar: calendar).reminder
        XCTAssertEqual(moved.dueAt, date(2026, 12, 23, 8))
        XCTAssertFalse(moved.isCompletionLocked(at: date(2026, 12, 23, 9), calendar: calendar))
    }

    // MARK: Monthly and yearly keep their day

    func testMonthlyKeepsItsDayWhenDoneEarlyOrLate() {
        let reminder = make(.calendarMonths, 1, due: date(2027, 1, 20, 9))
        XCTAssertEqual(next(reminder, done: date(2027, 1, 10, 9)), date(2027, 2, 20, 9))
        XCTAssertEqual(next(reminder, done: date(2027, 1, 20, 23)), date(2027, 2, 20, 9))
        XCTAssertEqual(next(reminder, done: date(2027, 1, 23, 9)), date(2027, 2, 20, 9))
        // Almost a month late: two days later would be too soon.
        XCTAssertEqual(next(reminder, done: date(2027, 2, 18, 9)), date(2027, 3, 20, 9))
        XCTAssertEqual(next(reminder, done: date(2027, 9, 21, 9)), date(2027, 10, 20, 9))
    }

    func testLateQuarterlyDewormingIsNeverRepeatedWithinDays() {
        let reminder = make(.calendarMonths, 3, due: date(2027, 1, 20, 9))
        XCTAssertEqual(next(reminder, done: date(2027, 4, 10, 9)), date(2027, 7, 20, 9))
        XCTAssertEqual(next(reminder, done: date(2027, 1, 25, 9)), date(2027, 4, 20, 9))
    }

    /// Far ahead of time the date that is already set stays, instead of leaving
    /// almost two intervals without a reminder.
    func testVeryEarlyCompletionDoesNotSkipACycle() {
        XCTAssertEqual(
            next(make(.calendarYears, 1, due: date(2027, 12, 1, 9)), done: date(2027, 1, 10, 9)), date(2027, 12, 1, 9)
        )
        XCTAssertEqual(
            next(make(.calendarMonths, 3, due: date(2027, 3, 20, 9)), done: date(2026, 12, 22, 9)), date(2027, 3, 20, 9)
        )
        let monthly = make(.calendarMonths, 1, due: date(2027, 1, 20, 9))
        let once = ReminderCompletionRule.complete(monthly, at: date(2027, 1, 19, 9), calendar: calendar).reminder
        let twice = ReminderCompletionRule.complete(once, at: date(2027, 1, 20, 9), calendar: calendar).reminder
        XCTAssertEqual(once.dueAt, date(2027, 2, 20, 9))
        XCTAssertEqual(twice.dueAt, date(2027, 2, 20, 9))
    }

    func testEveryCalendarCompletionLeavesAReasonableGap() {
        for months in [1, 3, 6, 12] {
            let reminder = make(.calendarMonths, months, due: date(2027, 1, 31, 9))
            for offset in stride(from: -700, through: 800, by: 7) {
                let done = calendar.date(byAdding: .day, value: offset, to: reminder.dueAt)!
                let gap = calendar.dateComponents([.day], from: done, to: next(reminder, done: done)!).day!
                XCTAssertGreaterThanOrEqual(gap, months * 14, "\(months) months, done \(offset) days after")
                // Done long before it was due, the date simply stays.
                XCTAssertLessThanOrEqual(gap, max(months * 47, -offset), "\(months) months, done \(offset) days after")
            }
        }
    }

    func testEndOfMonthComesBackAfterAShortMonth() {
        var reminder = make(.calendarMonths, 1, due: date(2027, 1, 31, 9))
        var days: [Int] = []
        for _ in 0 ..< 6 {
            reminder = ReminderCompletionRule.complete(reminder, at: reminder.dueAt, calendar: calendar).reminder
            days.append(calendar.component(.day, from: reminder.dueAt))
            XCTAssertEqual(calendar.component(.hour, from: reminder.dueAt), 9)
            XCTAssertEqual(calendar.component(.minute, from: reminder.dueAt), 0)
        }
        XCTAssertEqual(days, [28, 31, 30, 31, 30, 31])
    }

    func testLeapDayComesBackInTheNextLeapYear() {
        var reminder = make(.calendarYears, 1, due: date(2028, 2, 29, 9))
        var days: [Int] = []
        for _ in 0 ..< 4 {
            reminder = ReminderCompletionRule.complete(reminder, at: reminder.dueAt, calendar: calendar).reminder
            days.append(calendar.component(.day, from: reminder.dueAt))
        }
        XCTAssertEqual(days, [28, 28, 28, 29])
        XCTAssertEqual(calendar.component(.year, from: reminder.dueAt), 2032)
    }

    /// Seconds left over from picking a date are not a remembered day.
    func testLeftoverSecondsAreIgnored() {
        let reminder = make(.calendarMonths, 1, due: date(2027, 2, 28, 9).addingTimeInterval(30))
        XCTAssertEqual(next(reminder, done: reminder.dueAt), date(2027, 3, 28, 9))
    }

    func testAReminderReallySetForThe28thStaysThere() {
        let reminder = make(.calendarMonths, 1, due: date(2027, 2, 28, 9))
        XCTAssertEqual(next(reminder, done: reminder.dueAt), date(2027, 3, 28, 9))
    }

    func testRememberedDaySurvivesStorageAndIsClearedByPickingADate() throws {
        let reminder = ReminderCompletionRule.complete(
            make(.calendarMonths, 1, due: date(2027, 1, 31, 9)), at: date(2027, 1, 31, 9), calendar: calendar
        ).reminder
        let encoder = JSONEncoder(), decoder = JSONDecoder()
        encoder.dateEncodingStrategy = .iso8601
        decoder.dateDecodingStrategy = .iso8601
        let restored = try decoder.decode(ReminderItem.self, from: encoder.encode(reminder))
        XCTAssertEqual(MonthlyAnchor.day(of: restored, calendar: calendar), 31)
        func day(picking date: Date) -> Int {
            var edited = restored
            edited.dueAt = MonthlyAnchor.picked(date, replacing: restored.dueAt, calendar: calendar)
            return MonthlyAnchor.day(of: edited, calendar: calendar)
        }
        // A new time on the same day keeps the 31st, another day does not.
        XCTAssertEqual(day(picking: date(2027, 2, 28, 10)), 31)
        XCTAssertEqual(day(picking: date(2027, 2, 27, 9).addingTimeInterval(31)), 27)
    }

    // MARK: Doing it early, one-off, locking

    func testDoneOnceItCanStillBeDoneEarlyNextTime() {
        let reminder = make(.calendarMonths, 1, due: date(2027, 1, 20, 9), last: date(2026, 12, 20, 15))
        XCTAssertFalse(reminder.isCompletionLocked(at: date(2027, 1, 19, 15), calendar: calendar))
        XCTAssertFalse(reminder.isCompletionLocked(at: date(2026, 12, 21, 1), calendar: calendar))
        XCTAssertTrue(reminder.isCompletionLocked(at: date(2026, 12, 20, 23), calendar: calendar))
    }

    func testOneOffReminderEnds() {
        let outcome = ReminderCompletionRule.complete(
            make(.oneOff, nil, due: date(2027, 1, 20, 9)), at: date(2027, 1, 18, 9), calendar: calendar
        )
        XCTAssertFalse(outcome.reminder.isEnabled)
        XCTAssertNil(outcome.nextDueAt)
        XCTAssertEqual(outcome.reminder.dueAt, date(2027, 1, 20, 9))
    }

    func testTheRecordIsDatedToTheDayItWasDone() {
        let done = date(2026, 12, 21, 20)
        let outcome = ReminderCompletionRule.complete(
            make(.intervalDays, 30, due: date(2026, 12, 20, 9)), at: done, calendar: calendar
        )
        XCTAssertEqual(outcome.record.occurredAt, done)
        XCTAssertEqual(outcome.reminder.lastCompletedAt, done)
        XCTAssertTrue(outcome.record.isUntouchedReminderCompletion)
    }

    func testCompletionTimeIsNeverInTheFuture() {
        let now = date(2026, 12, 22, 7)
        XCTAssertEqual(ReminderCompletionRule.completionTime(on: date(2026, 12, 22, 23), now: now, calendar: calendar), now)
        XCTAssertEqual(ReminderCompletionRule.completionTime(on: date(2026, 12, 25), now: now, calendar: calendar), now)
        XCTAssertEqual(
            ReminderCompletionRule.completionTime(on: date(2026, 12, 20), now: now, calendar: calendar),
            date(2026, 12, 20, 7)
        )
    }

    // MARK: Helpers

    private func date(_ year: Int, _ month: Int, _ day: Int, _ hour: Int = 0, _ minute: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour, minute: minute))!
    }

    private func make(_ schedule: ScheduleType, _ interval: Int?, due: Date, last: Date? = nil) -> ReminderItem {
        ReminderItem(
            id: UUID(), petID: UUID(), title: "驱虫", kind: .internalDeworming, dueAt: due,
            scheduleType: schedule, intervalValue: interval, lastCompletedAt: last
        )
    }

    private func next(_ reminder: ReminderItem, done: Date) -> Date? {
        ReminderCompletionRule.nextDueAt(for: reminder, completedAt: done, calendar: calendar)
    }
}
