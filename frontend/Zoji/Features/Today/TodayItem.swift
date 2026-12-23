import Foundation

/// One line of "what do my pets need today".
struct TodayItem: Identifiable {
    enum State: Equatable {
        case open
        /// Done; the date is the day it is logged for.
        case done(Date)
    }

    let pet: SelectedPet
    let reminder: ReminderItem
    let state: State
    /// The date it was due before it was completed, so a row keeps its place
    /// when it is ticked off.
    let dueAt: Date

    var id: String { "\(pet.id)-\(reminder.id.uuidString)" }

    var isDone: Bool { state != .open }

    func isOverdue(now: Date = Date(), calendar: Calendar = .current) -> Bool {
        !isDone && dueAt < calendar.startOfDay(for: now)
    }

    func isEarly(now: Date = Date(), calendar: Calendar = .current) -> Bool {
        !isDone && calendar.startOfDay(for: dueAt) > calendar.startOfDay(for: now)
    }

    /// Everything of every pet: open reminders, and those completed today.
    ///
    /// - Parameter snapshots: completions made on this device. They tell what a
    ///   completed row looked like before, and keep it in sight for the rest of
    ///   the day it was tapped even when it is logged for an earlier one.
    static func all(
        for pets: [SelectedPet],
        snapshots: [UUID: ReminderCompletionSnapshot] = [:],
        now: Date = Date(),
        calendar: Calendar = .current
    ) -> [Self] {
        let tomorrow = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: now)) ?? now
        return pets.flatMap { pet in
            pet.allReminders.compactMap { reminder -> Self? in
                let snapshot = snapshots[reminder.id].flatMap {
                    Date.isSameMoment($0.completed.lastCompletedAt, reminder.lastCompletedAt) ? $0 : nil
                }
                let isSettled = !reminder.isEnabled || reminder.dueAt >= tomorrow
                if let completedAt = reminder.lastCompletedAt, isSettled,
                   calendar.isDate(completedAt, inSameDayAs: now)
                    || snapshot?.tappedAt.map({ calendar.isDate($0, inSameDayAs: now) }) == true {
                    return Self(
                        pet: pet, reminder: reminder, state: .done(completedAt),
                        dueAt: snapshot?.before.dueAt ?? completedAt
                    )
                }
                guard reminder.isEnabled else { return nil }
                return Self(pet: pet, reminder: reminder, state: .open, dueAt: reminder.dueAt)
            }
        }
        .sorted { ($0.dueAt, $0.id) < ($1.dueAt, $1.id) }
    }

    /// Overdue, due today, or ticked off today.
    static func today(_ items: [Self], now: Date = Date(), calendar: Calendar = .current) -> [Self] {
        let tomorrow = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: now)) ?? now
        return items.filter { $0.dueAt < tomorrow || $0.isDone }
    }

    static func countInNextWeek(_ items: [Self], now: Date = Date(), calendar: Calendar = .current) -> Int {
        let start = calendar.startOfDay(for: now)
        guard let tomorrow = calendar.date(byAdding: .day, value: 1, to: start),
              let end = calendar.date(byAdding: .day, value: 8, to: start) else { return 0 }
        return items.filter { !$0.isDone && $0.dueAt >= tomorrow && $0.dueAt < end }.count
    }

    // MARK: Text

    func status(now: Date = Date(), calendar: Calendar = .current) -> String {
        if case .done(let day) = state {
            return String(localized: "已完成 · \(ReminderText.loggedDay(day, now: now, calendar: calendar))", locale: L10n.locale)
        }
        let days = calendar.dateComponents(
            [.day], from: calendar.startOfDay(for: now), to: calendar.startOfDay(for: dueAt)
        ).day ?? 0
        switch days {
        case ..<0:
            return String(localized: "已逾期 \(-days) 天", locale: L10n.locale)
        case 0:
            let day = reminder.scheduleType == .intervalDays && reminder.intervalValue == 1
                ? L10n.string("每天") : L10n.string("今天")
            return "\(day) · \(Self.time(dueAt))"
        case 1:
            return "\(L10n.string("明天")) · \(ReminderText.day(dueAt, now: now))"
        default:
            return String(localized: "\(days) 天后", locale: L10n.locale) + " · \(ReminderText.day(dueAt, now: now))"
        }
    }

    /// What the status leaves out: "9:00 · 每 30 天", or when it is due next.
    func schedule(now: Date = Date(), calendar: Calendar = .current) -> String? {
        let isDaily = reminder.scheduleType == .intervalDays && reminder.intervalValue == 1
        let isToday = !isDone && calendar.isDate(dueAt, inSameDayAs: now)
        let when = isDone ? ReminderText.next(reminder) : isToday ? nil : Self.time(dueAt)
        let repeats = reminder.scheduleType == .oneOff || (isDaily && isToday)
            ? nil : ReminderRepeatOption.displayName(for: reminder)
        let parts = [when, repeats].compactMap { $0 }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    private static func time(_ date: Date) -> String {
        L10n.date(date, dateStyle: .omitted, timeStyle: .shortened)
    }

    func spokenLabel(now: Date = Date()) -> String {
        [
            L10n.dynamic(reminder.title), pet.pet.name,
            isDone ? nil : L10n.string("未完成"),
            status(now: now), schedule(now: now),
            pet.canEdit ? nil : L10n.string("仅查看")
        ]
        .compactMap { $0 }
        .joined(separator: L10n.string("undo.list.separator"))
    }
}
