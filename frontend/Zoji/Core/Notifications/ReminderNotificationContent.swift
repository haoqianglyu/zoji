import Foundation
import UserNotifications

/// The words and buttons of a reminder notification.
///
/// The lock screen shows the pet's name and what is due, as it always has:
/// never notes, places, costs or anything else from the records.
enum ReminderNotificationContent {
    enum Category {
        /// On or after the due day: can be ticked off or put off.
        static let due = "zoji.reminder.due"
        /// The same after 9 p.m., when an hour later would be bedtime.
        static let dueEvening = "zoji.reminder.due-evening"
        /// Days ahead. Ticking it off here would log it too early by mistake.
        static let notice = "zoji.reminder.notice"
    }

    enum Action {
        static let done = "zoji.reminder.action.done"
        static let snooze = "zoji.reminder.action.snooze"
        static let acknowledge = "zoji.reminder.action.ok"
    }

    enum Key {
        static let reminderID = "reminderID"
        static let petID = "petID"
        /// The date this notification is about. If the reminder has moved on by
        /// the time a button is tapped, someone already took care of it.
        static let dueAt = "dueAt"
    }

    static func make(
        reminder: ReminderItem,
        petName: String,
        advanceDay: Int,
        alertAt: Date,
        canComplete: Bool,
        calendar: Calendar = .current
    ) -> UNMutableNotificationContent {
        let title = L10n.dynamic(reminder.title)
        let content = UNMutableNotificationContent()
        content.title = String(localized: "\(petName) · \(title)", locale: L10n.locale)
        content.body = if advanceDay < 0 {
            String(localized: "\(title)已逾期 \(-advanceDay) 天", locale: L10n.locale)
        } else if advanceDay == 0 {
            String(localized: "今天的\(title)到时间了", locale: L10n.locale)
        } else {
            String(localized: "\(title)还有 \(advanceDay) 天", locale: L10n.locale)
        }
        content.sound = .default
        content.threadIdentifier = reminder.petID.uuidString
        content.userInfo = [
            Key.reminderID: reminder.id.uuidString,
            Key.petID: reminder.petID.uuidString,
            Key.dueAt: reminder.dueAt.timeIntervalSinceReferenceDate
        ]
        if canComplete {
            content.categoryIdentifier = advanceDay > 0
                ? Category.notice
                : ReminderSnooze.isEvening(alertAt, calendar: calendar) ? Category.dueEvening : Category.due
        }
        return content
    }

    static var categories: Set<UNNotificationCategory> {
        let done = UNNotificationAction(identifier: Action.done, title: L10n.string("做完了"))
        func snooze(_ title: String) -> UNNotificationAction {
            UNNotificationAction(identifier: Action.snooze, title: title)
        }
        return [
            UNNotificationCategory(
                identifier: Category.due,
                actions: [done, snooze(L10n.string("1 小时后再提醒"))],
                intentIdentifiers: []
            ),
            UNNotificationCategory(
                identifier: Category.dueEvening,
                actions: [done, snooze(L10n.string("明早再提醒"))],
                intentIdentifiers: []
            ),
            UNNotificationCategory(
                identifier: Category.notice,
                actions: [UNNotificationAction(identifier: Action.acknowledge, title: L10n.string("知道了"))],
                intentIdentifiers: []
            )
        ]
    }
}

/// "Remind me later": one extra notification that leaves the reminder alone.
/// Kept on this device, so planning all notifications again does not lose it.
struct ReminderSnooze: Codable, Equatable, Sendable {
    let reminderID: UUID
    let dueAt: Date
    let alertAt: Date

    func isWaiting(for reminder: ReminderItem, now: Date) -> Bool {
        alertAt > now && reminder.id == reminderID && reminder.isEnabled && Date.isSameMoment(reminder.dueAt, dueAt)
    }

    static let eveningHour = 21
    static let morningHour = 9

    /// From nine at night until seven in the morning.
    static func isEvening(_ date: Date, calendar: Calendar = .current) -> Bool {
        let hour = calendar.component(.hour, from: date)
        return hour >= eveningHour || hour < 7
    }

    /// An hour from now, or the next morning at nine once it is late.
    static func alertDate(
        from now: Date, untilMorning: Bool = false, calendar: Calendar = .current
    ) -> Date {
        let later = now.addingTimeInterval(60 * 60)
        guard untilMorning || isEvening(now, calendar: calendar) else { return later }
        return calendar.nextDate(
            after: now, matching: DateComponents(hour: morningHour, minute: 0), matchingPolicy: .nextTime
        ) ?? later
    }
}

struct ReminderSnoozeStore {
    static let storageKey = "zoji.reminder-snoozes.v1"
    var defaults: UserDefaults = .standard

    func all() -> [ReminderSnooze] {
        defaults.data(forKey: Self.storageKey)
            .flatMap { try? JSONDecoder().decode([ReminderSnooze].self, from: $0) } ?? []
    }

    func add(_ snooze: ReminderSnooze) {
        save(all().filter { $0.reminderID != snooze.reminderID } + [snooze])
    }

    /// Those still to come. Whether the reminder has moved on since is decided
    /// when the notifications are planned: a shared one may not be loaded yet.
    func upcoming(now: Date = Date()) -> [ReminderSnooze] {
        let stored = all()
        let upcoming = stored.filter { $0.alertAt > now }
        if upcoming != stored { save(upcoming) }
        return upcoming
    }

    private func save(_ snoozes: [ReminderSnooze]) {
        defaults.set(try? JSONEncoder().encode(snoozes), forKey: Self.storageKey)
    }
}
