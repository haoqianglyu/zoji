import Foundation

enum ReminderText {
    /// "1月23日". The year is added once the date is far enough away to be
    /// mistaken for this year's.
    static func day(_ date: Date, now: Date = Date()) -> String {
        date.formatted(style(for: date, now: now))
    }

    static func dayAndTime(_ date: Date, now: Date = Date()) -> String {
        "\(day(date, now: now)) \(L10n.date(date, dateStyle: .omitted, timeStyle: .shortened))"
    }

    private static func style(for date: Date, now: Date) -> Date.FormatStyle {
        let style = Date.FormatStyle.dateTime.month(.abbreviated).day().locale(L10n.locale)
        return abs(date.timeIntervalSince(now)) > 180 * 24 * 60 * 60 ? style.year() : style
    }

    /// "今天已完成", "12月22日已完成".
    static func completed(_ date: Date, now: Date = Date(), calendar: Calendar = .current) -> String {
        if calendar.isDate(date, inSameDayAs: now) { return L10n.string("undo.status.today") }
        if let yesterday = calendar.date(byAdding: .day, value: -1, to: now),
           calendar.isDate(date, inSameDayAs: yesterday) {
            return L10n.string("undo.status.yesterday")
        }
        return L10n.string("undo.status.day \(day(date, now: now))")
    }

    /// "今天", "昨天", "前天", or the date.
    static func loggedDay(
        _ date: Date, midSentence: Bool = false, now: Date = Date(), calendar: Calendar = .current
    ) -> String {
        let days = calendar.dateComponents(
            [.day], from: calendar.startOfDay(for: date), to: calendar.startOfDay(for: now)
        ).day ?? 0
        let name: String
        switch days {
        case ...0: name = L10n.string("今天")
        case 1: name = L10n.string("昨天")
        case 2: name = L10n.string("前天")
        default: return day(date, now: now)
        }
        return midSentence ? name.lowercased(with: L10n.locale) : name
    }

    static func next(_ reminder: ReminderItem, includesRepeat: Bool = false) -> String? {
        guard reminder.isEnabled else { return nil }
        let text = L10n.string("undo.status.next \(dayAndTime(reminder.dueAt))")
        guard includesRepeat, reminder.scheduleType != .oneOff else { return text }
        return "\(text) · \(ReminderRepeatOption.displayName(for: reminder))"
    }

    /// The whole row in one sentence for VoiceOver.
    static func spokenStatus(_ reminder: ReminderItem, includesRepeat: Bool = false) -> String {
        [
            L10n.dynamic(reminder.title),
            reminder.lastCompletedAt.map { completed($0) },
            next(reminder, includesRepeat: includesRepeat)
        ]
        .compactMap { $0 }
        .joined(separator: L10n.string("undo.list.separator"))
    }
}
