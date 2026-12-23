import Foundation

/// The one place that decides what completing a reminder means. The owner's
/// device, the family queue and direct uploads all call it.
enum ReminderCompletionRule {
    struct Outcome: Sendable {
        let reminder: ReminderItem
        let record: HealthRecord
        /// `nil` once a one-off reminder is done.
        var nextDueAt: Date? { reminder.isEnabled ? reminder.dueAt : nil }
    }

    /// - Parameter completedAt: when it was done, which may be an earlier day
    ///   than today. The record is dated to it and the next cycle counts from it.
    static func complete(
        _ reminder: ReminderItem,
        at completedAt: Date = .completionTime(),
        recordID: UUID = UUID(),
        calendar: Calendar = .current
    ) -> Outcome {
        var completed = reminder
        completed.lastCompletedAt = completedAt
        if let nextDueAt = nextDueAt(for: reminder, completedAt: completedAt, calendar: calendar) {
            completed.dueAt = nextDueAt
            completed.isEnabled = true
        } else {
            completed.isEnabled = false
        }
        return Outcome(reminder: completed, record: HealthRecord(
            id: recordID,
            petID: reminder.petID,
            kind: reminder.kind,
            title: reminder.title,
            occurredAt: completedAt,
            notes: HealthRecord.reminderCompletionNoteMarker
        ))
    }

    /// "Every N days" counts from the day it was done. "Monthly" and "yearly"
    /// keep their day of the month, choosing the cycle closest to a full
    /// interval after that day, so doing it a little early or late never
    /// shortens the next gap to a few days.
    static func nextDueAt(
        for reminder: ReminderItem,
        completedAt: Date,
        calendar: Calendar = .current
    ) -> Date? {
        guard let interval = reminder.intervalValue, interval > 0 else { return nil }
        let months: Int
        switch reminder.scheduleType {
        case .oneOff: return nil
        case .intervalDays:
            return ReminderCalculator.nextDueDate(
                after: completedAt,
                scheduleType: .intervalDays,
                intervalValue: interval,
                preservingTimeFrom: reminder.dueAt,
                calendar: calendar
            )
        case .calendarMonths, .preset: months = interval
        case .calendarYears: months = interval * 12
        }

        guard let target = calendar.date(byAdding: .month, value: months, to: completedAt) else { return nil }
        let elapsed = calendar.dateComponents([.month], from: reminder.dueAt, to: target).month ?? months
        let around = Int((Double(elapsed) / Double(months)).rounded(.down))
        let completedDay = calendar.startOfDay(for: completedAt)
        // Far ahead of time, the date that is already set can be the closest one.
        return (max(0, around - 1) ... max(0, around) + 2)
            .compactMap { MonthlyAnchor.dueAt(of: reminder, movedByMonths: $0 * months, calendar: calendar) }
            .filter { calendar.startOfDay(for: $0) > completedDay }
            .min { lhs, rhs in
                let left = abs(lhs.timeIntervalSince(target)), right = abs(rhs.timeIntervalSince(target))
                return left == right ? lhs > rhs : left < right
            }
    }

    /// The moment to store for something done on `day`: now for today, the same
    /// time of day for an earlier one. Never in the future.
    static func completionTime(on day: Date, now: Date = .completionTime(), calendar: Calendar = .current) -> Date {
        guard !calendar.isDate(day, inSameDayAs: now), day < now else { return now }
        let time = calendar.dateComponents([.hour, .minute, .second], from: now)
        return calendar.date(
            bySettingHour: time.hour ?? 12, minute: time.minute ?? 0, second: time.second ?? 0, of: day
        ) ?? day
    }

    /// The earliest day a completion may be moved to: not before the one it follows.
    static func earliestDay(for reminder: ReminderItem, calendar: Calendar = .current) -> Date? {
        reminder.lastCompletedAt.map { calendar.startOfDay(for: $0) }
    }
}

/// Remembers that a monthly reminder belongs to the 29th, 30th or 31st while it
/// sits on the last day of a shorter month.
///
/// The day is kept in the due date's seconds, which nothing shows or schedules
/// by. This needs no new stored field, syncs like the date itself, and older
/// versions simply ignore it. Only a completion writes it, and every version
/// has always set the seconds to zero when completing, so seconds left over
/// from picking a date are never mistaken for a day.
enum MonthlyAnchor {
    static func day(of reminder: ReminderItem, calendar: Calendar) -> Int {
        let day = calendar.component(.day, from: reminder.dueAt)
        guard reminder.lastCompletedAt != nil else { return day }
        let marker = calendar.component(.second, from: reminder.dueAt)
        let lastDay = calendar.range(of: .day, in: .month, for: reminder.dueAt)?.count ?? day
        return day == lastDay && marker > day && marker <= 31 ? marker : day
    }

    static func dueAt(of reminder: ReminderItem, movedByMonths months: Int, calendar: Calendar) -> Date? {
        let dueAt = reminder.dueAt
        let anchor = day(of: reminder, calendar: calendar)
        var components = calendar.dateComponents([.year, .month], from: dueAt)
        components.month = (components.month ?? 1) + months
        components.day = 1
        guard let firstOfMonth = calendar.date(from: components),
              let lastDay = calendar.range(of: .day, in: .month, for: firstOfMonth)?.count,
              let date = calendar.date(byAdding: .day, value: min(anchor, lastDay) - 1, to: firstOfMonth) else {
            return nil
        }
        let time = calendar.dateComponents([.hour, .minute], from: dueAt)
        return calendar.date(
            bySettingHour: time.hour ?? 0,
            minute: time.minute ?? 0,
            second: anchor > lastDay ? anchor : 0,
            of: date
        )
    }

    /// What to store for a date the user picked. Another day starts over without
    /// a remembered one; a new time on the same day keeps it.
    static func picked(_ date: Date, replacing original: Date?, calendar: Calendar = .current) -> Date {
        if date == original { return date }
        let minute = calendar.dateInterval(of: .minute, for: date)?.start ?? date
        guard let original, calendar.isDate(date, inSameDayAs: original) else { return minute }
        return minute.addingTimeInterval(TimeInterval(calendar.component(.second, from: original)))
    }
}
