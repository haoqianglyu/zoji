import Foundation

/// The short list the home screen widget shows. It is all the widget ever
/// gets: names and dates of what is due, no records, notes or photos.
struct TodayChecklist: Codable, Equatable, Sendable {
    struct Item: Codable, Equatable, Identifiable, Sendable {
        let reminderID: UUID
        let title: String
        let petName: String
        let dueAt: Date
        /// Off for a pet this person may only look at.
        let canComplete: Bool
        var isDone = false

        var id: UUID { reminderID }
    }

    let writtenAt: Date
    /// `AppColorTheme`'s raw value.
    let theme: String
    let items: [Item]
    var hasPets = true

    /// Older than this, the list may be missing things and says so.
    static let lifetime: TimeInterval = 24 * 60 * 60

    func isOutdated(at date: Date) -> Bool { date.timeIntervalSince(writtenAt) >= Self.lifetime }

    /// Overdue and due by the end of `date`'s day, with the circles ticked on
    /// the widget already filled in.
    func items(on date: Date, pending: [PendingCheck], calendar: Calendar = .current) -> [Item] {
        guard let tomorrow = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: date)) else { return [] }
        let isSameDay = calendar.isDate(writtenAt, inSameDayAs: date)
        return items.compactMap { item in
            var item = item
            if pending.contains(where: { $0.reminderID == item.reminderID && $0.dueAt == item.dueAt }) {
                item.isDone = true
            } else if item.isDone, !isSameDay {
                // Yesterday's finished things make room for today.
                return nil
            }
            return item.dueAt < tomorrow || item.isDone ? item : nil
        }
    }
}

/// What the widget shows, and from when.
struct TodayChecklistState: Equatable, Sendable {
    enum Content: Equatable, Sendable {
        case items([TodayChecklist.Item])
        case empty
        /// The list is a day old, or there is none yet.
        case outdated
    }

    let date: Date
    let content: Content

    /// Now, after midnight, and once the list is too old to be trusted.
    static func timeline(
        checklist: TodayChecklist?, pending: [PendingCheck], now: Date, calendar: Calendar = .current
    ) -> [Self] {
        guard let checklist else { return [Self(date: now, content: .outdated)] }
        let midnight = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: now)) ?? now
        let end = checklist.writtenAt.addingTimeInterval(TodayChecklist.lifetime)
        return Set([now, midnight, end]).filter { $0 >= now }.sorted().map { date in
            if checklist.isOutdated(at: date) { return Self(date: date, content: .outdated) }
            let items = checklist.items(on: date, pending: pending, calendar: calendar)
            return Self(date: date, content: items.isEmpty ? .empty : .items(items))
        }
    }
}

/// A circle ticked on the widget, waiting for the app to do the real work.
struct PendingCheck: Codable, Equatable, Sendable {
    let reminderID: UUID
    let dueAt: Date
    let tappedAt: Date
}

/// The folder app and widget share. The app alone writes the list, and every
/// ticked circle is a file of its own, so the two never overwrite each other.
struct TodayChecklistStore: Sendable {
    static let appGroup = "group.com.haoqianglyu.zoji"

    let folder: URL

    /// `nil` where the App Group is not set up; the widget then stays empty.
    init?() {
        guard let folder = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: Self.appGroup) else {
            return nil
        }
        self.init(folder: folder.appendingPathComponent("today", isDirectory: true))
    }

    init(folder: URL) { self.folder = folder }

    private var listURL: URL { folder.appendingPathComponent("checklist.json") }
    private var pendingFolder: URL { folder.appendingPathComponent("pending", isDirectory: true) }
    private func pendingURL(_ reminderID: UUID) -> URL {
        pendingFolder.appendingPathComponent("\(reminderID.uuidString).json")
    }

    func checklist() -> TodayChecklist? {
        (try? Data(contentsOf: listURL)).flatMap { try? JSONDecoder().decode(TodayChecklist.self, from: $0) }
    }

    func save(_ checklist: TodayChecklist) throws {
        try write(checklist, to: listURL)
    }

    func pending() -> [PendingCheck] {
        let files = (try? FileManager.default.contentsOfDirectory(at: pendingFolder, includingPropertiesForKeys: nil)) ?? []
        return files.compactMap { url in
            (try? Data(contentsOf: url)).flatMap { try? JSONDecoder().decode(PendingCheck.self, from: $0) }
        }
        .sorted { $0.tappedAt < $1.tappedAt }
    }

    /// Ticks an item, or takes the tick back while the app has not seen it.
    func toggle(_ reminderID: UUID, now: Date = Date()) throws {
        if FileManager.default.fileExists(atPath: pendingURL(reminderID).path) {
            try FileManager.default.removeItem(at: pendingURL(reminderID))
            return
        }
        guard let item = checklist()?.items.first(where: { $0.reminderID == reminderID }),
              item.canComplete, !item.isDone else { return }
        try write(PendingCheck(reminderID: reminderID, dueAt: item.dueAt, tappedAt: now), to: pendingURL(reminderID))
    }

    func remove(_ check: PendingCheck) {
        try? FileManager.default.removeItem(at: pendingURL(check.reminderID))
    }

    private func write(_ value: some Encodable, to url: URL) throws {
        try FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(), withIntermediateDirectories: true
        )
        try JSONEncoder().encode(value).write(
            to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication]
        )
    }
}
