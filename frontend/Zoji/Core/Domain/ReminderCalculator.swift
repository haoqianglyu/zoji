import Foundation
import UserNotifications

enum ReminderCalculator {
    static func nextDueDate(
        after completedAt: Date,
        scheduleType: ScheduleType,
        intervalValue: Int?,
        preservingTimeFrom timeSource: Date? = nil,
        calendar: Calendar = .current
    ) -> Date? {
        let calculatedDate: Date? = switch scheduleType {
        case .oneOff:
            nil
        case .intervalDays:
            intervalValue.flatMap { calendar.date(byAdding: .day, value: $0, to: completedAt) }
        case .calendarMonths, .preset:
            intervalValue.flatMap { calendar.date(byAdding: .month, value: $0, to: completedAt) }
        case .calendarYears:
            intervalValue.flatMap { calendar.date(byAdding: .year, value: $0, to: completedAt) }
        }

        guard let calculatedDate, let timeSource else { return calculatedDate }
        let time = calendar.dateComponents([.hour, .minute], from: timeSource)
        return calendar.date(
            bySettingHour: time.hour ?? 0,
            minute: time.minute ?? 0,
            second: 0,
            of: calculatedDate
        )
    }
}

/// One local notification of a reminder.
struct PlannedReminderNotification: Equatable, Sendable {
    let reminder: ReminderItem
    let petName: String
    /// Positive values are days before the due date; negative values are days overdue.
    let advanceDay: Int
    let alertAt: Date
    /// Whether this device may tick the reminder off.
    var canComplete = true
    /// The extra alert after "remind me later".
    var isSnooze = false

    /// Not one of the first three repeats of something due within two months.
    fileprivate(set) var isExtraRepeat = false

    var reminderID: UUID { reminder.id }

    fileprivate var key: String { "\(reminderID.uuidString).\(isSnooze ? "later" : String(advanceDay))" }
}

/// A pet that someone else shares, whose reminders ring on this device as well.
struct FamilyAlertSource: Equatable, Sendable {
    let petName: String
    let canComplete: Bool
    let reminders: [ReminderItem]
}

/// Decides which notifications to schedule. iOS keeps at most 64 per app, so all
/// reminders share one list and the notifications that come first get the slots.
/// The rest follow later, because the list is planned again at every launch.
enum ReminderNotificationPlanner {
    /// A few of the 64 stay free for other notifications.
    static let maximumCount = 60
    /// Enough for about two months without opening the app.
    private static let overdueAlertCount = 10

    struct Plan: Equatable {
        let notifications: [PlannedReminderNotification]
        /// Whether an alert on or before a due date has to wait for a slot.
        /// Repeats for overdue reminders do not count.
        let leavesOutAlerts: Bool
    }

    static func plan(
        for reminders: [ReminderItem],
        petNames: [UUID: String],
        family: [FamilyAlertSource] = [],
        snoozes: [ReminderSnooze] = [],
        now: Date = Date(),
        calendar: Calendar = .current
    ) -> Plan {
        let own = reminders.compactMap { reminder in
            petNames[reminder.petID].map { Source(reminder: reminder, petName: $0, canComplete: true) }
        }
        let ownIDs = Set(own.map(\.reminder.id))
        let shared = family.flatMap { source in
            source.reminders.filter { !ownIDs.contains($0.id) }.map {
                Source(reminder: $0, petName: source.petName, canComplete: source.canComplete)
            }
        }
        let candidates = (own + shared).filter(\.reminder.isEnabled).flatMap { source in
            let horizon = calendar.date(byAdding: .month, value: 2, to: now) ?? now
            var repeats = 0
            let days = alertDays(for: source.reminder, now: now, calendar: calendar).map { day in
                var alert = PlannedReminderNotification(
                    reminder: source.reminder,
                    petName: source.petName,
                    advanceDay: day.advanceDay,
                    alertAt: day.alertAt,
                    canComplete: source.canComplete
                )
                if day.advanceDay < 0 { repeats += 1 }
                alert.isExtraRepeat = repeats > 3 || repeats > 0 && source.reminder.dueAt > horizon
                return alert
            }
            let later = snoozes.first { $0.isWaiting(for: source.reminder, now: now) }.map { snooze in
                PlannedReminderNotification(
                    reminder: source.reminder,
                    petName: source.petName,
                    advanceDay: -daysOverdue(source.reminder, at: snooze.alertAt, calendar: calendar),
                    alertAt: snooze.alertAt,
                    canComplete: source.canComplete,
                    isSnooze: true
                )
            }
            return days + (later.map { [$0] } ?? [])
        }
        let sorted = candidates.sorted {
            // A fixed order among simultaneous alerts, so the choice is stable.
            ($0.alertAt, -$0.advanceDay, $0.reminderID.uuidString)
                < ($1.alertAt, -$1.advanceDay, $1.reminderID.uuidString)
        }
        // Whoever asked to be reminded later is, whatever else is due before.
        let later = sorted.filter(\.isSnooze).prefix(maximumCount)
        let others = sorted.filter { !$0.isSnooze }
        let slots = maximumCount - later.count
        // No first alert has to wait for the repeats of something else. What is
        // left over goes to the repeats that come first.
        let ordered = others.filter { !$0.isExtraRepeat } + others.filter(\.isExtraRepeat)
        let planned = Set((later + ordered.prefix(slots)).map(\.key))
        return Plan(
            notifications: sorted.filter { planned.contains($0.key) },
            leavesOutAlerts: ordered.dropFirst(slots).contains { $0.advanceDay >= 0 }
        )
    }

    private struct Source {
        let reminder: ReminderItem
        let petName: String
        let canComplete: Bool
    }

    /// Calendar days, so an alert put off until the next morning says one day.
    private static func daysOverdue(_ reminder: ReminderItem, at date: Date, calendar: Calendar) -> Int {
        max(0, calendar.dateComponents(
            [.day], from: calendar.startOfDay(for: reminder.dueAt), to: calendar.startOfDay(for: date)
        ).day ?? 0)
    }

    /// The chosen days before and on the due date, then 1, 3 and 7 days after it
    /// and then once a week.
    private static func alertDays(
        for reminder: ReminderItem,
        now: Date,
        calendar: Calendar
    ) -> [(advanceDay: Int, alertAt: Date)] {
        func alert(_ advanceDay: Int) -> (advanceDay: Int, alertAt: Date)? {
            guard let alertAt = calendar.date(byAdding: .day, value: -advanceDay, to: reminder.dueAt),
                  alertAt > now else { return nil }
            return (advanceDay, alertAt)
        }

        let upcoming = Set(reminder.advanceDays.filter { $0 >= 0 }).compactMap(alert)
        let daysOverdue = max(0, calendar.dateComponents([.day], from: reminder.dueAt, to: now).day ?? 0)
        let firstWeek = daysOverdue / 7
        let overdueDays = [1, 3].filter { $0 >= daysOverdue }
            + (max(1, firstWeek) ... firstWeek + overdueAlertCount + 1).map { $0 * 7 }
        return upcoming + overdueDays.compactMap { alert(-$0) }.prefix(overdueAlertCount)
    }
}

protocol ReminderNotificationScheduling: Sendable {
    func requestAuthorization() async -> Bool
    /// Makes the pending reminder notifications exactly these.
    func replaceAllNotifications(with notifications: [PlannedReminderNotification]) async throws
}

struct LocalReminderNotificationScheduler: ReminderNotificationScheduling, @unchecked Sendable {
    private let identifierPrefix = "zoji.reminder."

    func requestAuthorization() async -> Bool {
        do {
            return try await UNUserNotificationCenter.current().requestAuthorization(
                options: [.alert, .badge, .sound]
            )
        } catch {
            return false
        }
    }

    func replaceAllNotifications(with notifications: [PlannedReminderNotification]) async throws {
        let center = UNUserNotificationCenter.current()
        let planned = Set(notifications.map(identifier))
        // First, so that the new ones never exceed the system's limit.
        let outdated = await center.pendingNotificationRequests()
            .map(\.identifier)
            .filter { $0.hasPrefix(identifierPrefix) && !planned.contains($0) }
        center.removePendingNotificationRequests(withIdentifiers: outdated)

        let settings = await center.notificationSettings()
        guard settings.authorizationStatus == .authorized || settings.authorizationStatus == .provisional else {
            return
        }

        var failure: Error?
        for notification in notifications {
            do {
                try await center.add(request(for: notification))
            } catch {
                failure = error
            }
        }
        if let failure { throw failure }
    }

    private func identifier(for notification: PlannedReminderNotification) -> String {
        identifierPrefix + notification.key
    }

    private func request(for notification: PlannedReminderNotification) -> UNNotificationRequest {
        let content = ReminderNotificationContent.make(
            reminder: notification.reminder,
            petName: notification.petName,
            advanceDay: notification.advanceDay,
            alertAt: notification.alertAt,
            canComplete: notification.canComplete
        )
        let components = Calendar.current.dateComponents(
            [.year, .month, .day, .hour, .minute],
            from: notification.alertAt
        )
        return UNNotificationRequest(
            identifier: identifier(for: notification),
            content: content,
            trigger: UNCalendarNotificationTrigger(dateMatching: components, repeats: false)
        )
    }
}

struct NoOpReminderNotificationScheduler: ReminderNotificationScheduling {
    func requestAuthorization() async -> Bool { true }
    func replaceAllNotifications(with notifications: [PlannedReminderNotification]) async throws { }
}
