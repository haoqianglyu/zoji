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
    let reminderID: UUID
    let petID: UUID
    let petName: String
    let title: String
    /// Positive values are days before the due date; negative values are days overdue.
    let advanceDay: Int
    let alertAt: Date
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
        now: Date = Date(),
        calendar: Calendar = .current
    ) -> Plan {
        let candidates = reminders.flatMap { reminder -> [PlannedReminderNotification] in
            guard reminder.isEnabled, let petName = petNames[reminder.petID] else { return [] }
            return alertDays(for: reminder, now: now, calendar: calendar).map { day in
                PlannedReminderNotification(
                    reminderID: reminder.id,
                    petID: reminder.petID,
                    petName: petName,
                    title: reminder.title,
                    advanceDay: day.advanceDay,
                    alertAt: day.alertAt
                )
            }
        }
        let sorted = candidates.sorted {
            // A fixed order among simultaneous alerts, so the choice is stable.
            ($0.alertAt, -$0.advanceDay, $0.reminderID.uuidString)
                < ($1.alertAt, -$1.advanceDay, $1.reminderID.uuidString)
        }
        return Plan(
            notifications: Array(sorted.prefix(maximumCount)),
            leavesOutAlerts: sorted.dropFirst(maximumCount).contains { $0.advanceDay >= 0 }
        )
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
        "\(identifierPrefix)\(notification.reminderID.uuidString).\(notification.advanceDay)"
    }

    private func request(for notification: PlannedReminderNotification) -> UNNotificationRequest {
        let petName = notification.petName
        let advanceDay = notification.advanceDay
        let content = UNMutableNotificationContent()
        let localizedReminderTitle = L10n.dynamic(notification.title)
        content.title = L10n.string("Zoji 健康提醒")
        content.body = if advanceDay < 0 {
            L10n.usesEnglish
                ? "\(petName)’s “\(localizedReminderTitle)” is \(-advanceDay) \(advanceDay == -1 ? "day" : "days") overdue"
                : "\(petName) 的“\(localizedReminderTitle)”已逾期 \(-advanceDay) 天"
        } else if advanceDay == 0 {
            String(
                localized: "今天该为 \(petName) 安排：\(localizedReminderTitle)",
                locale: L10n.locale
            )
        } else {
            String(
                localized: "\(petName) 的“\(localizedReminderTitle)”还有 \(advanceDay) 天",
                locale: L10n.locale
            )
        }
        content.sound = .default
        content.userInfo = [
            "reminderID": notification.reminderID.uuidString,
            "petID": notification.petID.uuidString
        ]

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
