import Foundation

/// What a reminder looked like immediately before and after its latest
/// completion, plus the record that completion created.
///
/// Kept only on the device that made the completion. It is never written to
/// SwiftData or CloudKit, so older versions of the app are unaffected.
struct ReminderCompletionSnapshot: Codable, Hashable, Sendable {
    let before: ReminderItem
    let completed: ReminderItem
    let record: HealthRecord
    /// When the circle was tapped, which can be a later day than the one the
    /// completion is logged for.
    var tappedAt: Date? = Date()
    /// Off when the date before was worked out, not seen. `nil` means certain.
    var isCertain: Bool?
}

actor ReminderCompletionHistory {
    static let shared = ReminderCompletionHistory()

    private static let maximumEntries = 300
    private let fileURL: URL
    private var snapshots: [UUID: ReminderCompletionSnapshot]?

    init(directory: URL? = nil) {
        let directory = directory ?? (
            FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
                ?? FileManager.default.temporaryDirectory
        ).appendingPathComponent("Zoji", isDirectory: true)
        fileURL = directory.appendingPathComponent("reminder-completions.json")
    }

    /// Losing this file only costs the one-tap undo, so a failed write is not
    /// worth interrupting a completion that has already been saved.
    func remember(_ snapshot: ReminderCompletionSnapshot) {
        var values = load()
        values[snapshot.before.id] = snapshot
        if values.count > Self.maximumEntries {
            let oldest = values.values
                .sorted { ($0.completed.lastCompletedAt ?? .distantPast) < ($1.completed.lastCompletedAt ?? .distantPast) }
                .prefix(values.count - Self.maximumEntries)
            for snapshot in oldest { values.removeValue(forKey: snapshot.before.id) }
        }
        save(values)
    }

    func snapshot(reminderID: UUID) -> ReminderCompletionSnapshot? {
        load()[reminderID]
    }

    func snapshot(recordID: UUID) -> ReminderCompletionSnapshot? {
        load().values.first { $0.record.id == recordID }
    }

    func all() -> [UUID: ReminderCompletionSnapshot] { load() }

    /// The completion counted from the family's version, not from the one this
    /// device had. Undoing it has to lead back to that.
    func correct(recordID: UUID, before: ReminderItem, completed: ReminderItem) {
        guard let snapshot = snapshot(recordID: recordID) else { return }
        remember(ReminderCompletionSnapshot(
            before: before, completed: completed, record: snapshot.record,
            tappedAt: snapshot.tappedAt, isCertain: snapshot.isCertain
        ))
    }

    func snapshots(petID: UUID) -> [ReminderCompletionSnapshot] {
        load().values.filter { $0.before.petID == petID }
    }

    func completionDates() -> [UUID: Date] {
        load().compactMapValues(\.completed.lastCompletedAt)
    }

    func forget(reminderID: UUID) {
        var values = load()
        guard values.removeValue(forKey: reminderID) != nil else { return }
        save(values)
    }

    func forget(petID: UUID) {
        let values = load()
        let remaining = values.filter { $0.value.before.petID != petID }
        guard remaining.count != values.count else { return }
        save(remaining)
    }

    private func load() -> [UUID: ReminderCompletionSnapshot] {
        if let snapshots { return snapshots }
        let values = (try? Data(contentsOf: fileURL))
            .flatMap { try? JSONDecoder().decode([ReminderCompletionSnapshot].self, from: $0) } ?? []
        let loaded = Dictionary(values.map { ($0.before.id, $0) }, uniquingKeysWith: { _, latest in latest })
        snapshots = loaded
        return loaded
    }

    private func save(_ values: [UUID: ReminderCompletionSnapshot]) {
        snapshots = values
        try? FileManager.default.createDirectory(
            at: fileURL.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        try? JSONEncoder().encode(Array(values.values))
            .write(to: fileURL, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }
}

enum ReminderUndoError: LocalizedError, Equatable {
    /// Already undone, or completed again in the meantime.
    case noLongerLatest
    /// Several records could belong to the completion.
    case ambiguousRecord
    /// The record changed while the user was deciding, so they are asked anew.
    case recordChanged
    /// Only the person who completed it and the pet's owner may undo.
    case notAllowed

    var errorDescription: String? {
        switch self {
        case .noLongerLatest: L10n.string("undo.error.noLongerLatest")
        case .ambiguousRecord: L10n.string("undo.error.ambiguousRecord")
        case .recordChanged: L10n.string("undo.error.recordChanged")
        case .notAllowed: L10n.string("undo.shared.notAllowed")
        }
    }
}

/// Everything needed to take back a reminder's latest completion.
struct ReminderUndoPlan: Hashable, Sendable {
    enum DateSource: Hashable, Sendable {
        /// The date is certain and needs no confirmation.
        case known
        /// Recomputed from the previous completion.
        case estimated
        /// No trace of the old date; the completion day stands in for it.
        case unknown
    }

    let completed: ReminderItem
    var before: ReminderItem
    let dateSource: DateSource
    /// The record the completion created, as it is now. `nil` once deleted.
    let record: HealthRecord?
    /// The record no longer matches what the completion wrote.
    let recordWasEdited: Bool
    /// Another reminder was created from the record, so it has to stay.
    let recordIsReferenced: Bool
    /// More than one record could be the one this completion wrote. Undo is
    /// refused rather than guessing.
    let recordIsAmbiguous: Bool

    /// - Returns: `nil` when the reminder has never been completed.
    init?(
        reminder: ReminderItem,
        records: [HealthRecord],
        reminders: [ReminderItem],
        snapshot: ReminderCompletionSnapshot?,
        calendar: Calendar = .current
    ) {
        guard let completedAt = reminder.lastCompletedAt else { return nil }
        let petRecords = records.filter { $0.petID == reminder.petID }

        if let snapshot, Date.isSameMoment(snapshot.completed.lastCompletedAt, completedAt) {
            completed = snapshot.completed
            before = snapshot.before
            dateSource = snapshot.isCertain == false ? .estimated : .known
            record = petRecords.first { $0.id == snapshot.record.id }
            recordWasEdited = record.map { !$0.hasSameContent(as: snapshot.record) } ?? false
            recordIsAmbiguous = false
        } else {
            completed = reminder
            // Names can be edited, so they do not prove which completion wrote a
            // record. It is only trusted if nothing else happened to this pet in
            // the same second and it still has the reminder's name.
            let candidates = petRecords.filter { Date.isSameMoment($0.occurredAt, completedAt) }
            let isAlone = !reminders.contains {
                $0.id != reminder.id && $0.petID == reminder.petID
                    && Date.isSameMoment($0.lastCompletedAt, completedAt)
            }
            recordIsAmbiguous = !isAlone || candidates.count > 1
                || candidates.contains { !$0.matches(reminder) }
            record = recordIsAmbiguous ? nil : candidates.first
            recordWasEdited = record.map { !$0.isUntouchedReminderCompletion } ?? false
            (before, dateSource) = Self.reconstruct(
                reminder,
                completedAt: completedAt,
                records: petRecords,
                calendar: calendar
            )
        }
        let recordID = record?.id
        recordIsReferenced = recordID != nil && reminders.contains { $0.sourceRecordID == recordID }
    }

    struct Move {
        let reminder: ReminderItem
        /// What to remember, so the moved completion can still be taken back.
        let snapshot: ReminderCompletionSnapshot
    }

    /// The same completion, done on another day.
    func moving(_ current: ReminderItem, to completedAt: Date, now: Date = Date()) throws -> Move {
        guard !recordIsAmbiguous else { throw ReminderUndoError.ambiguousRecord }
        guard let restored = ReminderUndo.restoring(current, completed: completed, before: before) else {
            throw ReminderUndoError.noLongerLatest
        }
        guard completedAt <= now else { throw HealthRecordValidationError.dateInFuture }
        // Counted from the date it really had, not from one picked since.
        var original = restored
        original.dueAt = before.dueAt
        // Under the name it had when it was completed, like the record.
        original.title = completed.title
        original.kind = completed.kind
        // The record as a completion writes it: whatever was added to the real
        // one since then still counts as an edit when this is undone.
        let outcome = ReminderCompletionRule.complete(original, at: completedAt, recordID: record?.id ?? UUID())
        var moved = outcome.reminder
        moved.title = current.title
        moved.kind = current.kind
        // A date picked after completing belongs to the user and stays. The
        // snapshot keeps the rule's own date, which is how undo tells them apart.
        if !Date.isSameMoment(current.dueAt, completed.dueAt) {
            moved.dueAt = current.dueAt
            moved.isEnabled = current.isEnabled
        }
        var snapshot = ReminderCompletionSnapshot(
            before: before, completed: outcome.reminder, record: outcome.record
        )
        snapshot.isCertain = dateSource == .known
        return Move(reminder: moved, snapshot: snapshot)
    }

    /// The completion's record with only its day changed; `nil` once deleted.
    func movedRecord(to completedAt: Date) -> HealthRecord? {
        guard var record else { return nil }
        record.occurredAt = completedAt
        record.timeZoneIdentifier = TimeZone.autoupdatingCurrent.identifier
        return record.withoutAttachmentData()
    }

    /// The reminder as it was before the completion preceding this one, as far
    /// as its day of the month is concerned.
    private static func twoCyclesEarlier(_ reminder: ReminderItem, calendar: Calendar) -> ReminderItem {
        guard let months = reminder.intervalMonths,
              let dueAt = MonthlyAnchor.dueAt(of: reminder, movedByMonths: -2 * months, calendar: calendar) else {
            return reminder
        }
        var earlier = reminder
        earlier.dueAt = dueAt
        return earlier
    }

    /// The record to delete, checked against how it looks at this moment. The
    /// plan may be minutes old if the user was asked something first.
    ///
    /// - Returns: `nil` when nothing should be deleted.
    func recordToDelete(records: [HealthRecord], reminders: [ReminderItem]) throws -> HealthRecord? {
        guard !recordIsAmbiguous else { throw ReminderUndoError.ambiguousRecord }
        guard !recordIsReferenced, let record,
              let current = records.first(where: { $0.id == record.id }) else { return nil }
        guard current.hasSameContent(as: record),
              !reminders.contains(where: { $0.sourceRecordID == record.id }) else {
            throw ReminderUndoError.recordChanged
        }
        return current
    }

    private static func reconstruct(
        _ reminder: ReminderItem,
        completedAt: Date,
        records: [HealthRecord],
        calendar: Calendar
    ) -> (ReminderItem, DateSource) {
        let previous = records
            .filter {
                $0.isUntouchedReminderCompletion && $0.kind == reminder.kind && $0.title == reminder.title
                    && $0.occurredAt < completedAt && !Date.isSameMoment($0.occurredAt, completedAt)
            }
            .max { $0.occurredAt < $1.occurredAt }

        var before = reminder
        // Completing switches off a one-off reminder only.
        if reminder.scheduleType == .oneOff { before.isEnabled = true }
        before.lastCompletedAt = previous?.occurredAt
        // Completing a one-off reminder never moves its date, and a record with
        // the same name must come from a different reminder.
        guard reminder.scheduleType != .oneOff else {
            before.lastCompletedAt = nil
            return (before, .known)
        }

        if let previous, let dueAt = ReminderCompletionRule.nextDueAt(
            for: twoCyclesEarlier(reminder, calendar: calendar),
            completedAt: previous.occurredAt,
            calendar: calendar
        ) {
            before.dueAt = dueAt
            return (before, .estimated)
        }
        // A monthly or yearly reminder still knows its day.
        if let months = reminder.intervalMonths,
           let dueAt = MonthlyAnchor.dueAt(of: reminder, movedByMonths: -months, calendar: calendar) {
            before.dueAt = dueAt
            return (before, .unknown)
        }
        let time = calendar.dateComponents([.hour, .minute], from: reminder.dueAt)
        before.dueAt = calendar.date(
            bySettingHour: time.hour ?? 0,
            minute: time.minute ?? 0,
            second: 0,
            of: completedAt
        ) ?? completedAt
        return (before, .unknown)
    }
}

enum ReminderUndo {
    /// Reverses a completion field by field. A date changed after completing
    /// belongs to the user and is kept; everything the completion did not touch
    /// comes from `current`.
    ///
    /// - Returns: `nil` when `current` no longer carries this completion.
    static func restoring(
        _ current: ReminderItem,
        completed: ReminderItem,
        before: ReminderItem
    ) -> ReminderItem? {
        guard current.lastCompletedAt != nil,
              Date.isSameMoment(current.lastCompletedAt, completed.lastCompletedAt) else { return nil }
        var restored = current
        restored.lastCompletedAt = before.lastCompletedAt
        if current.isEnabled == completed.isEnabled {
            restored.isEnabled = before.isEnabled
        }
        if Date.isSameMoment(current.dueAt, completed.dueAt) {
            restored.dueAt = before.dueAt
        }
        return restored
    }

    enum Resolution: Equatable, Sendable {
        case apply(deletesRecord: Bool)
        /// In place already: this upload is a retry, or someone else undid it.
        case alreadyDone(deletesRecord: Bool)
        case refused(ReminderUndoRefusal)
    }

    /// Checks an undo against the family's copy just before it is saved.
    ///
    /// Nothing is merged: if anyone touched the reminder or the record since,
    /// the undo is dropped and their version stands.
    ///
    /// - Parameters:
    ///   - expected: the reminder as it was on this device when undo was tapped.
    ///   - seenRecord: the record to delete as the user saw it; `nil` to keep it.
    static func resolve(
        server: ReminderItem,
        expected: ReminderItem,
        restored: ReminderItem,
        seenRecord: HealthRecord?,
        serverRecord: HealthRecord?
    ) -> Resolution {
        let isRetry = server.hasSameState(as: restored)
        guard isRetry || server.hasSameState(as: expected) else { return .refused(.reminderChanged) }
        if let seenRecord {
            if let serverRecord {
                guard serverRecord.hasSameContent(as: seenRecord) else {
                    return .refused(isRetry ? .recordKept : .recordChanged)
                }
            } else if !isRetry {
                // Deleted by someone. Two phones that complete in the same
                // second both add their record, so it is not missing for that.
                return .refused(.recordChanged)
            }
        }
        let deletesRecord = seenRecord != nil && serverRecord != nil
        return isRetry ? .alreadyDone(deletesRecord: deletesRecord) : .apply(deletesRecord: deletesRecord)
    }

    /// CloudKit checks the version of what it saves but never of what it
    /// deletes. The undo therefore saves the record first, and deletes it only
    /// while it still has the version that save produced.
    static func mayDeleteRecord(savedVersion: String?, currentVersion: String?) -> Bool {
        savedVersion != nil && savedVersion == currentVersion
    }

    enum MoveResolution: Equatable, Sendable {
        case apply, alreadyDone, refused
    }

    /// Checks a change of day the same way: it only applies to exactly the
    /// completion the user saw, never on top of someone else's.
    static func resolveMove(
        server: ReminderItem,
        expected: ReminderItem,
        moved: ReminderItem,
        seenRecord: HealthRecord?,
        movedRecord: HealthRecord?,
        serverRecord: HealthRecord?
    ) -> MoveResolution {
        if server.hasSameState(as: moved) { return .alreadyDone }
        guard server.hasSameState(as: expected) else { return .refused }
        guard let seenRecord, let movedRecord else { return .apply }
        guard let serverRecord,
              serverRecord.hasSameContent(as: seenRecord) || serverRecord.hasSameContent(as: movedRecord) else {
            return .refused
        }
        return .apply
    }

    /// The reminder whose latest completion created this record.
    static func reminder(
        completedBy record: HealthRecord,
        in reminders: [ReminderItem],
        snapshot: ReminderCompletionSnapshot?
    ) -> ReminderItem? {
        if let snapshot,
           let reminder = reminders.first(where: { $0.id == snapshot.before.id }) {
            return Date.isSameMoment(reminder.lastCompletedAt, snapshot.completed.lastCompletedAt) ? reminder : nil
        }
        let completedThen = reminders.filter {
            $0.petID == record.petID && $0.lastCompletedAt != nil
                && Date.isSameMoment($0.lastCompletedAt, record.occurredAt)
        }
        guard completedThen.count == 1, record.matches(completedThen[0]) else { return nil }
        return completedThen[0]
    }
}

/// Someone saved or deleted one of the undo's records since it was read.
struct ReminderUndoConflict: Error { }

/// The steps of an undo on the family's copy, apart from how they are sent.
struct ReminderUndoUpload {
    struct State {
        /// `nil` once someone deleted it.
        let reminder: ReminderItem?
        let record: HealthRecord?
    }

    let expected: ReminderItem
    let restored: ReminderItem
    let seenRecord: HealthRecord?

    let read: () async throws -> State
    /// Saves the reminder, if given, and the record, if asked to, in one step
    /// that throws `ReminderUndoConflict` if either changed since `read`.
    /// Returns the record's new version.
    let save: (_ reminder: ReminderItem?, _ savesRecord: Bool) async throws -> String?
    /// `nil` once the record is gone.
    let recordVersion: () async throws -> String?
    let deleteRecord: () async throws -> Void

    /// Any other error leaves the change queued, and running it again picks up
    /// where it stopped.
    func run(isolation: isolated (any Actor)? = #isolation) async throws -> ReminderUndoRefusal? {
        var isRestored = false
        for _ in 0 ..< 2 {
            let state = try await read()
            let deletesRecord: Bool
            switch ReminderUndo.resolve(
                // Without a reminder only its completion's record is left.
                server: state.reminder ?? restored,
                expected: expected,
                restored: restored,
                seenRecord: seenRecord,
                serverRecord: state.record
            ) {
            case .refused(let refusal):
                return refusal
            case .alreadyDone(let deletes):
                isRestored = true
                deletesRecord = deletes
                if !deletes { return nil }
            case .apply(let deletes):
                isRestored = false
                deletesRecord = deletes
            }
            let savedVersion: String?
            do {
                savedVersion = try await save(isRestored ? nil : restored, deletesRecord)
            } catch is ReminderUndoConflict {
                continue
            }
            guard deletesRecord, let currentVersion = try await recordVersion() else { return nil }
            guard ReminderUndo.mayDeleteRecord(
                savedVersion: savedVersion,
                currentVersion: currentVersion
            ) else { return .recordKept }
            try await deleteRecord()
            return nil
        }
        return isRestored ? .recordKept : .reminderChanged
    }
}

/// How the family's copy answered an undo when it did not simply apply.
enum ReminderUndoRefusal: Equatable, Sendable {
    case reminderChanged
    case recordChanged
    /// The completion was to be moved to another day, not taken back.
    case dayNotChanged
    /// The reminder was restored, but the record changed at the last moment and
    /// was left alone.
    case recordKept
}

extension ReminderItem {
    /// Set for reminders that follow the calendar instead of counting days.
    var intervalMonths: Int? {
        switch scheduleType {
        case .calendarMonths, .preset: intervalValue
        case .calendarYears: intervalValue.map { $0 * 12 }
        case .oneOff, .intervalDays: nil
        }
    }

    func hasSameState(as other: ReminderItem) -> Bool {
        id == other.id && petID == other.petID && sourceRecordID == other.sourceRecordID
            && title == other.title && kind == other.kind
            && Date.isSameMoment(dueAt, other.dueAt)
            && scheduleType == other.scheduleType && intervalValue == other.intervalValue
            && Set(advanceDays) == Set(other.advanceDays) && isEnabled == other.isEnabled
            && Date.isSameMoment(lastCompletedAt, other.lastCompletedAt)
    }

    /// The compact undo button is offered for a day. After that the reminder's
    /// own page and the record still offer it.
    func offersQuickUndo(now: Date = Date()) -> Bool {
        guard let lastCompletedAt else { return false }
        return now.timeIntervalSince(lastCompletedAt) < 24 * 60 * 60
    }
}

extension HealthRecord {
    /// Still exactly what completing a reminder writes.
    var isUntouchedReminderCompletion: Bool {
        notes == Self.reminderCompletionNoteMarker
            && attachments.isEmpty && providerName == nil && costCents == nil
    }

    /// Named and filed like a completion of this reminder.
    func matches(_ reminder: ReminderItem) -> Bool {
        petID == reminder.petID && kind == reminder.kind && title == reminder.title
    }

    /// Compares what the owner can see and edit. Attachments are compared by
    /// identity because lightweight copies carry no data.
    func hasSameContent(as other: HealthRecord) -> Bool {
        kind == other.kind && title == other.title
            && Date.isSameMoment(occurredAt, other.occurredAt)
            && providerName == other.providerName && costCents == other.costCents
            && notes == other.notes
            && Set(attachments.map(\.id)) == Set(other.attachments.map(\.id))
    }

    func withoutAttachmentData() -> HealthRecord {
        var record = self
        for index in record.attachments.indices { record.attachments[index].data = Data() }
        return record
    }

    /// A record kept after its completion was undone is an ordinary record. If
    /// the marker stayed, a later undo would mistake it for a completion.
    func detachedFromReminderCompletion() -> HealthRecord? {
        guard notes == Self.reminderCompletionNoteMarker else { return nil }
        var record = self
        record.notes = nil
        return record
    }
}

extension Date {
    /// The family's copy stores whole seconds, so a completion is dated to the
    /// second from the start and reads the same everywhere.
    static func completionTime() -> Date {
        Date(timeIntervalSinceReferenceDate: Date().timeIntervalSinceReferenceDate.rounded(.down))
    }

    /// Treats dates as equal when they differ only by the fraction of a second
    /// that sharing drops.
    static func isSameMoment(_ lhs: Date?, _ rhs: Date?) -> Bool {
        switch (lhs, rhs) {
        case (nil, nil): true
        case (let lhs?, let rhs?):
            lhs.timeIntervalSince1970.rounded(.down) == rhs.timeIntervalSince1970.rounded(.down)
                || abs(lhs.timeIntervalSince(rhs)) < 0.01
        default: false
        }
    }
}
