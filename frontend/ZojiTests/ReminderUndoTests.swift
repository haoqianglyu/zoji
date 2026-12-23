import CloudKit
import XCTest
@testable import Zoji

/// Fictional pets, records and reminders only.
@MainActor
final class ReminderUndoTests: XCTestCase {
    private let petID = UUID()
    private var directory: URL!
    private var calendar: Calendar { .current }

    override func setUp() async throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: directory)
    }

    // MARK: On this device

    func testUndoPutsEverythingBack() async throws {
        let reminder = makeReminder(due: hours(-1), lastCompletedAt: days(-30))
        let env = makeEnvironment([reminder])
        let nextDueAt = try await env.store.completeReminder(id: reminder.id)
        XCTAssertNotNil(nextDueAt)
        XCTAssertEqual(env.store.records.count, 1)
        XCTAssertNotEqual(env.store.reminders[0], reminder)

        let plan = try await undoPlan(env.store, reminder.id)
        XCTAssertEqual(plan.dateSource, .known)
        XCTAssertFalse(plan.recordWasEdited)
        try await env.store.undoReminderCompletion(plan, deletingRecord: true)

        XCTAssertEqual(env.store.reminders, [reminder])
        XCTAssertTrue(env.store.records.isEmpty)
        let savedReminder = await env.reminders.values[reminder.id]
        let savedRecords = await env.records.values
        let scheduled = await env.notifications.scheduled[reminder.id]
        XCTAssertEqual(savedReminder, reminder)
        XCTAssertTrue(savedRecords.isEmpty)
        XCTAssertEqual(scheduled, firstAlert(reminder))
    }

    func testUndoRevivesAOneOffReminder() async throws {
        let reminder = makeReminder(due: hours(-1), schedule: .oneOff, interval: nil)
        let env = makeEnvironment([reminder])
        _ = try await env.store.completeReminder(id: reminder.id)
        XCTAssertFalse(env.store.reminders[0].isEnabled)
        let removed = await env.notifications.scheduled[reminder.id]
        XCTAssertNil(removed)

        try await env.store.undoReminderCompletion(undoPlan(env.store, reminder.id), deletingRecord: true)
        XCTAssertEqual(env.store.reminders, [reminder])
        let scheduled = await env.notifications.scheduled[reminder.id]
        XCTAssertEqual(scheduled, firstAlert(reminder))
    }

    func testUndoSurvivesRelaunch() async throws {
        let reminder = makeReminder(due: hours(-1))
        let env = makeEnvironment([reminder])
        _ = try await env.store.completeReminder(id: reminder.id)

        let relaunched = AppStore(
            selectedPetID: petID, pets: env.store.pets, reminders: env.store.reminders,
            records: env.store.records, hospitals: [],
            completionHistory: ReminderCompletionHistory(directory: directory)
        )
        let plan = try await undoPlan(relaunched, reminder.id)
        XCTAssertEqual(plan.dateSource, .known)
        try await relaunched.undoReminderCompletion(plan, deletingRecord: true)
        XCTAssertEqual(relaunched.reminders, [reminder])
    }

    func testSecondTapDoesNothing() async throws {
        let reminder = makeReminder(due: hours(-1), lastCompletedAt: days(-30))
        let env = makeEnvironment([reminder])
        _ = try await env.store.completeReminder(id: reminder.id)
        let plan = try await undoPlan(env.store, reminder.id)

        async let first: ReminderItem? = try? env.store.undoReminderCompletion(plan, deletingRecord: true)
        async let second: ReminderItem? = try? env.store.undoReminderCompletion(plan, deletingRecord: true)
        let results = await [first, second]
        XCTAssertEqual(results.compactMap { $0 }.count, 1)
        XCTAssertEqual(env.store.reminders, [reminder])

        do {
            try await env.store.undoReminderCompletion(plan, deletingRecord: true)
            XCTFail("An undone completion was undone again")
        } catch {
            XCTAssertEqual(error as? ReminderUndoError, .noLongerLatest)
        }
    }

    func testCompleteUndoCompleteLeavesOneRecord() async throws {
        let reminder = makeReminder(due: hours(-1))
        let env = makeEnvironment([reminder])
        _ = try await env.store.completeReminder(id: reminder.id)
        try await env.store.undoReminderCompletion(undoPlan(env.store, reminder.id), deletingRecord: true)
        _ = try await env.store.completeReminder(id: reminder.id)
        XCTAssertEqual(env.store.records.count, 1)
        XCTAssertTrue(env.store.reminders[0].isCompletionLocked())
    }

    func testEditsMadeAfterCompletingSurvive() async throws {
        let reminder = makeReminder(due: hours(-1))
        let env = makeEnvironment([reminder])
        _ = try await env.store.completeReminder(id: reminder.id)
        let newDate = days(50)
        try await env.store.updateReminder(
            id: reminder.id, petID: petID, title: "新名字", kind: .externalDeworming, dueAt: newDate,
            scheduleType: .intervalDays, intervalValue: 20, advanceDays: [3, 0]
        )
        try await env.store.undoReminderCompletion(undoPlan(env.store, reminder.id), deletingRecord: true)
        let restored = env.store.reminders[0]
        XCTAssertEqual(restored.title, "新名字")
        XCTAssertEqual(restored.kind, .externalDeworming)
        XCTAssertEqual(restored.dueAt, newDate)
        XCTAssertEqual(restored.intervalValue, 20)
        XCTAssertEqual(restored.advanceDays, [3, 0])
        XCTAssertNil(restored.lastCompletedAt)
    }

    func testRenamingAloneStillRestoresTheDate() async throws {
        let reminder = makeReminder(due: hours(-1))
        let env = makeEnvironment([reminder])
        _ = try await env.store.completeReminder(id: reminder.id)
        let completed = env.store.reminders[0]
        try await env.store.updateReminder(
            id: reminder.id, petID: petID, title: "新名字", kind: completed.kind, dueAt: completed.dueAt,
            scheduleType: completed.scheduleType, intervalValue: completed.intervalValue,
            advanceDays: completed.advanceDays
        )
        try await env.store.undoReminderCompletion(undoPlan(env.store, reminder.id), deletingRecord: true)
        XCTAssertEqual(env.store.reminders[0].title, "新名字")
        XCTAssertEqual(env.store.reminders[0].dueAt, reminder.dueAt)
    }

    func testEditedRecordIsReportedAndCanBeKeptOrDeleted() async throws {
        for deletes in [false, true] {
            let reminder = makeReminder(due: hours(-1))
            let env = makeEnvironment([reminder])
            _ = try await env.store.completeReminder(id: reminder.id)
            let record = env.store.records[0]
            let photo = HealthRecordAttachment(data: Data([1, 2, 3]))
            try await env.store.updateHealthRecord(
                id: record.id, kind: record.kind, title: record.title, occurredAt: record.occurredAt,
                providerName: nil, costCents: nil, notes: record.notes, attachments: [photo]
            )
            let plan = try await undoPlan(env.store, reminder.id)
            XCTAssertTrue(plan.recordWasEdited)
            try await env.store.undoReminderCompletion(plan, deletingRecord: deletes)

            XCTAssertEqual(env.store.reminders, [reminder])
            let saved = await env.records.values[record.id]
            if deletes {
                XCTAssertNil(saved)
                XCTAssertTrue(env.store.records.isEmpty)
            } else {
                // The photo itself is still there, not just its placeholder.
                XCTAssertEqual(saved?.attachments, [photo])
                XCTAssertNil(saved?.notes)
                XCTAssertEqual(env.store.records.map(\.id), [record.id])
                XCTAssertNil(env.store.records[0].notes)
            }
        }
    }

    func testEveryEditableFieldCountsAsAnEdit() {
        let original = completionRecord(at: days(-1))
        XCTAssertTrue(original.hasSameContent(as: original))
        let edits: [(inout HealthRecord) -> Void] = [
            { $0.title = "x" }, { $0.kind = .vaccine }, { $0.occurredAt += 60 }, { $0.providerName = "x" },
            { $0.costCents = 1 }, { $0.notes = "x" }, { $0.attachments = [HealthRecordAttachment(data: Data([1]))] }
        ]
        for edit in edits {
            var edited = original
            edit(&edited)
            XCTAssertFalse(edited.hasSameContent(as: original))
        }
    }

    func testDeletedRecordDoesNotBlockUndo() async throws {
        let reminder = makeReminder(due: hours(-1))
        let env = makeEnvironment([reminder])
        _ = try await env.store.completeReminder(id: reminder.id)
        try await env.store.deleteHealthRecord(id: env.store.records[0].id)
        let plan = try await undoPlan(env.store, reminder.id)
        XCTAssertNil(plan.record)
        try await env.store.undoReminderCompletion(plan, deletingRecord: true)
        XCTAssertEqual(env.store.reminders, [reminder])
    }

    func testRecordUsedByAnotherReminderIsKept() throws {
        let completedAt = days(-1)
        let record = completionRecord(at: completedAt)
        let reminder = makeReminder(due: days(29), lastCompletedAt: completedAt)
        var linked = makeReminder(due: days(10))
        linked = ReminderItem(
            id: linked.id, petID: petID, sourceRecordID: record.id, title: linked.title,
            kind: linked.kind, dueAt: linked.dueAt
        )
        let plan = try XCTUnwrap(ReminderUndoPlan(
            reminder: reminder, records: [record], reminders: [reminder, linked], snapshot: nil
        ))
        XCTAssertTrue(plan.recordIsReferenced)
    }

    func testRecordEditedWhileDecidingIsNotDeleted() async throws {
        let reminder = makeReminder(due: hours(-1))
        let env = makeEnvironment([reminder])
        _ = try await env.store.completeReminder(id: reminder.id)
        let completed = env.store.reminders
        let plan = try await undoPlan(env.store, reminder.id)
        let record = env.store.records[0]
        try await env.store.updateHealthRecord(
            id: record.id, kind: record.kind, title: record.title, occurredAt: record.occurredAt,
            providerName: nil, costCents: nil, notes: "后来写的备注"
        )
        do {
            try await env.store.undoReminderCompletion(plan, deletingRecord: true)
            XCTFail("An edited record was deleted without asking")
        } catch {
            XCTAssertEqual(error as? ReminderUndoError, .recordChanged)
        }
        XCTAssertEqual(env.store.reminders, completed)
        XCTAssertEqual(env.store.records.first?.notes, "后来写的备注")
        // Asking again now reports the edit.
        let again = try await undoPlan(env.store, reminder.id)
        XCTAssertTrue(again.recordWasEdited)
    }

    func testAnythingElseInTheSameSecondRefusesTheUndo() throws {
        let completedAt = days(-1)
        func plan(_ records: [HealthRecord], others: [ReminderItem] = []) throws -> ReminderUndoPlan {
            let reminder = makeReminder(due: days(29), lastCompletedAt: completedAt)
            return try XCTUnwrap(ReminderUndoPlan(
                reminder: reminder, records: records, reminders: [reminder] + others, snapshot: nil
            ))
        }
        var renamed = completionRecord(at: completedAt)
        renamed.title = "改过的名字"
        // Two of the same name, one renamed since: the other must not be taken
        // for this reminder's.
        XCTAssertTrue(try plan([completionRecord(at: completedAt), renamed]).recordIsAmbiguous)
        XCTAssertTrue(try plan([renamed]).recordIsAmbiguous)
        let twin = makeReminder(due: days(29), lastCompletedAt: completedAt)
        XCTAssertTrue(try plan([completionRecord(at: completedAt)], others: [twin]).recordIsAmbiguous)
        // Even with another name: records and reminders can be renamed.
        var other = twin
        other.title = "体外驱虫"
        XCTAssertTrue(try plan([completionRecord(at: completedAt)], others: [other]).recordIsAmbiguous)
        XCTAssertFalse(try plan([completionRecord(at: completedAt)]).recordIsAmbiguous)
        // The record was deleted before: only the reminder is restored.
        let gone = try plan([])
        XCTAssertNil(gone.record)
        XCTAssertFalse(gone.recordIsAmbiguous)
    }

    func testRecordPageFindsOnlyItsOwnReminder() {
        let completedAt = days(-1)
        let reminder = makeReminder(due: days(29), lastCompletedAt: completedAt)
        var other = completionRecord(at: completedAt)
        other.title = "体外驱虫"
        let own = completionRecord(at: completedAt)
        XCTAssertEqual(ReminderUndo.reminder(completedBy: own, in: [reminder], snapshot: nil)?.id, reminder.id)
        XCTAssertNil(ReminderUndo.reminder(completedBy: other, in: [reminder], snapshot: nil))
        let twin = makeReminder(due: days(29), lastCompletedAt: completedAt)
        XCTAssertNil(ReminderUndo.reminder(completedBy: own, in: [reminder, twin], snapshot: nil))
        var renamedTwin = twin
        renamedTwin.title = "体外驱虫"
        XCTAssertNil(ReminderUndo.reminder(completedBy: own, in: [reminder, renamedTwin], snapshot: nil))
    }

    func testTwoMatchingRecordsRefuseTheUndo() async throws {
        let completedAt = days(-1)
        let reminder = makeReminder(due: days(29), lastCompletedAt: completedAt)
        let twins = [completionRecord(at: completedAt), completionRecord(at: completedAt)]
        let store = AppStore(
            selectedPetID: petID, pets: [Pet(id: petID, name: "测试", species: .cat)],
            reminders: [reminder], records: twins, hospitals: [],
            completionHistory: ReminderCompletionHistory(directory: directory)
        )
        let plan = try await undoPlan(store, reminder.id)
        XCTAssertTrue(plan.recordIsAmbiguous)
        for deletes in [true, false] {
            do {
                try await store.undoReminderCompletion(plan, deletingRecord: deletes)
                XCTFail("Undo guessed between two records")
            } catch {
                XCTAssertEqual(error as? ReminderUndoError, .ambiguousRecord)
            }
        }
        XCTAssertEqual(store.reminders, [reminder])
        XCTAssertEqual(store.records, twins)
        // This device's own snapshot settles it.
        let known = try XCTUnwrap(ReminderUndoPlan(
            reminder: reminder, records: twins, reminders: [reminder],
            snapshot: ReminderCompletionSnapshot(
                before: makeReminder(due: days(-1)), completed: reminder, record: twins[1]
            )
        ))
        XCTAssertFalse(known.recordIsAmbiguous)
        XCTAssertEqual(known.record?.id, twins[1].id)
    }

    func testDisablingAfterCompletingSurvives() throws {
        let before = makeReminder(due: days(-1))
        var completed = before
        completed.lastCompletedAt = hours(-1)
        completed.dueAt = days(30)
        var disabled = completed
        disabled.isEnabled = false
        let restored = try XCTUnwrap(ReminderUndo.restoring(disabled, completed: completed, before: before))
        XCTAssertFalse(restored.isEnabled)
        XCTAssertEqual(restored.dueAt, before.dueAt)
    }

    func testFailedSaveChangesNothing() async throws {
        let reminder = makeReminder(due: hours(-1))
        let env = makeEnvironment([reminder])
        _ = try await env.store.completeReminder(id: reminder.id)
        let completed = env.store.reminders
        let plan = try await undoPlan(env.store, reminder.id)
        await env.records.failDeletes()
        do {
            try await env.store.undoReminderCompletion(plan, deletingRecord: true)
            XCTFail("Undo reported success although the record could not be deleted")
        } catch { }
        XCTAssertEqual(env.store.reminders, completed)
        XCTAssertEqual(env.store.records.count, 1)
        let saved = await env.reminders.values[reminder.id]
        XCTAssertEqual(saved, completed[0])
        // The snapshot is still there for another attempt.
        let retry = try await undoPlan(env.store, reminder.id)
        XCTAssertEqual(retry.dateSource, .known)
    }

    // MARK: Without a snapshot

    func testPreviousDateIsRecomputedFromTheCompletionBefore() throws {
        let previous = calendar.date(from: DateComponents(year: 2026, month: 11, day: 17, hour: 8, minute: 40))!
        let latest = calendar.date(from: DateComponents(year: 2026, month: 12, day: 23, hour: 8, minute: 42))!
        let due = calendar.date(from: DateComponents(year: 2027, month: 1, day: 23, hour: 7, minute: 15))!
        let reminder = makeReminder(due: due, lastCompletedAt: latest)
        let records = [completionRecord(at: latest), completionRecord(at: previous)]
        let plan = try XCTUnwrap(ReminderUndoPlan(
            reminder: reminder, records: records, reminders: [reminder], snapshot: nil, calendar: calendar
        ))
        XCTAssertEqual(plan.dateSource, .estimated)
        XCTAssertEqual(plan.record?.id, records[0].id)
        XCTAssertFalse(plan.recordWasEdited)
        XCTAssertEqual(plan.before.lastCompletedAt, previous)
        XCTAssertEqual(
            plan.before.dueAt,
            calendar.date(from: DateComponents(year: 2026, month: 12, day: 17, hour: 7, minute: 15))
        )
    }

    func testUnknownDateFallsBackToTheCompletionDay() throws {
        let latest = calendar.date(from: DateComponents(year: 2026, month: 12, day: 23, hour: 20))!
        let due = calendar.date(from: DateComponents(year: 2027, month: 1, day: 23, hour: 7, minute: 15))!
        let reminder = makeReminder(due: due, lastCompletedAt: latest)
        // An unrelated completion must not be taken for the previous one.
        var other = completionRecord(at: days(-40, from: latest))
        other.title = "疫苗接种"
        let plan = try XCTUnwrap(ReminderUndoPlan(
            reminder: reminder, records: [completionRecord(at: latest), other], reminders: [reminder],
            snapshot: nil, calendar: calendar
        ))
        XCTAssertEqual(plan.dateSource, .unknown)
        XCTAssertNil(plan.before.lastCompletedAt)
        XCTAssertEqual(
            plan.before.dueAt,
            calendar.date(from: DateComponents(year: 2026, month: 12, day: 23, hour: 7, minute: 15))
        )
    }

    func testOldOneOffCompletionNeedsNoDate() throws {
        var reminder = makeReminder(due: days(-3), schedule: .oneOff, interval: nil, lastCompletedAt: days(-2))
        reminder.isEnabled = false
        let plan = try XCTUnwrap(ReminderUndoPlan(
            reminder: reminder, records: [completionRecord(at: days(-2))], reminders: [reminder], snapshot: nil
        ))
        XCTAssertEqual(plan.dateSource, .known)
        XCTAssertTrue(plan.before.isEnabled)
        XCTAssertEqual(plan.before.dueAt, reminder.dueAt)
    }

    func testStaleSnapshotIsIgnoredAfterACompletionElsewhere() throws {
        let before = makeReminder(due: days(-31))
        var completed = before
        completed.lastCompletedAt = days(-30)
        let snapshot = ReminderCompletionSnapshot(
            before: before, completed: completed, record: completionRecord(at: days(-30))
        )
        var current = completed
        current.lastCompletedAt = days(-1)
        current.dueAt = days(29)
        let plan = try XCTUnwrap(ReminderUndoPlan(
            reminder: current, records: [snapshot.record, completionRecord(at: days(-1))],
            reminders: [current], snapshot: snapshot
        ))
        XCTAssertNotEqual(plan.dateSource, .known)
        XCTAssertEqual(plan.completed, current)
    }

    func testNeverCompletedReminderHasNoPlan() {
        let reminder = makeReminder(due: days(1))
        XCTAssertNil(ReminderUndoPlan(reminder: reminder, records: [], reminders: [], snapshot: nil))
    }

    // MARK: Family sharing

    /// One phone completes, then undoes, with nobody else involved.
    func testSharedUndoRestoresTheFamilyCopy() {
        let family = makeFamilyCompletion()
        var server = FamilyCopy(reminder: family.completed, records: [family.record])
        XCTAssertNil(server.receive(undo(family)))
        XCTAssertEqual(server.reminder, family.before)
        XCTAssertTrue(server.records.isEmpty)
        // The reply was lost and the same undo is sent again.
        XCTAssertNil(server.receive(undo(family)))
        XCTAssertEqual(server.reminder, family.before)
    }

    /// A completes, B edits, A undoes: B's edit stands.
    func testUndoIsRefusedAfterAnyLaterChange() {
        let family = makeFamilyCompletion()
        let edits: [(inout ReminderItem) -> Void] = [
            { $0.title = "家人改的名字" }, { $0.dueAt += 86_400 }, { $0.intervalValue = 3 },
            { $0.advanceDays = [7] }, { $0.isEnabled = false }, { $0.lastCompletedAt = Date() + 60 }
        ]
        for edit in edits {
            var edited = family.completed
            edit(&edited)
            var server = FamilyCopy(reminder: edited, records: [family.record])
            XCTAssertEqual(server.receive(undo(family)), .reminderChanged)
            XCTAssertEqual(server.reminder, edited)
            XCTAssertEqual(server.records, [family.record])
        }
    }

    func testUndoIsRefusedAfterTheRecordWasEdited() {
        let family = makeFamilyCompletion()
        var edited = family.record
        edited.attachments = [HealthRecordAttachment(data: Data([1]))]
        var server = FamilyCopy(reminder: family.completed, records: [edited])
        XCTAssertEqual(server.receive(undo(family)), .recordChanged)
        XCTAssertEqual(server.reminder, family.completed)
        XCTAssertEqual(server.records, [edited])
    }

    /// Runs the real steps against a copy that something happens to midway.
    private final class UndoServer {
        enum Step { case save, version, delete }
        var reminder: ReminderItem?
        var record: HealthRecord?
        var before: [Step: () throws -> Void] = [:]
        private(set) var version = 0
        private var readVersion: Int?
        private var readReminder: ReminderItem?

        init(_ reminder: ReminderItem, _ record: HealthRecord?) {
            self.reminder = reminder
            self.record = record
        }

        func edit(_ change: () -> Void) {
            change()
            version += 1
        }

        private func reach(_ step: Step) throws { try before.removeValue(forKey: step)?() }

        func send(expected: ReminderItem, restored: ReminderItem, record seen: HealthRecord?) async throws -> ReminderUndoRefusal? {
            try await ReminderUndoUpload(
                expected: expected, restored: restored, seenRecord: seen,
                read: {
                    self.readVersion = self.version
                    self.readReminder = self.reminder
                    return .init(reminder: self.reminder, record: seen == nil ? nil : self.record)
                },
                save: { reminder, savesRecord in
                    try self.reach(.save)
                    let isStale = (savesRecord && (self.version != self.readVersion || self.record == nil))
                        || (reminder != nil && self.reminder != self.readReminder)
                    if isStale { throw ReminderUndoConflict() }
                    if let reminder { self.reminder = reminder }
                    if savesRecord { self.version += 1 }
                    return savesRecord ? "\(self.version)" : nil
                },
                recordVersion: {
                    try self.reach(.version)
                    return self.record == nil ? nil : "\(self.version)"
                },
                deleteRecord: {
                    try self.reach(.delete)
                    self.record = nil
                }
            ).run()
        }
    }

    private struct Offline: Error { }

    func testUndoStepsSucceedAndResumeAfterAFailureAtAnyStep() async throws {
        let family = makeFamilyCompletion()
        for step in [nil, UndoServer.Step.save, .version, .delete] {
            let server = UndoServer(family.completed, family.record)
            if let step { server.before[step] = { throw Offline() } }
            func send() async throws -> ReminderUndoRefusal? {
                try await server.send(expected: family.completed, restored: family.before, record: family.record)
            }
            if step != nil {
                do {
                    _ = try await send()
                    XCTFail("The failure was swallowed")
                } catch { XCTAssertTrue(error is Offline) }
            }
            let result = try await send()
            XCTAssertNil(result)
            XCTAssertEqual(server.reminder, family.before)
            XCTAssertNil(server.record)
        }
    }

    func testEditBetweenSaveAndDeletionKeepsTheRecord() async throws {
        let family = makeFamilyCompletion()
        var edited = family.record
        edited.notes = "家人写的备注"
        // Right after the save, and also after a failed deletion was queued.
        for failsFirst in [false, true] {
            let server = UndoServer(family.completed, family.record)
            if failsFirst {
                server.before[.delete] = { throw Offline() }
                _ = try? await server.send(
                    expected: family.completed, restored: family.before, record: family.record
                )
                server.edit { server.record = edited }
            } else {
                server.before[.version] = { server.edit { server.record = edited } }
            }
            let result = try await server.send(
                expected: family.completed, restored: family.before, record: family.record
            )
            XCTAssertEqual(result, .recordKept)
            XCTAssertEqual(server.reminder, family.before)
            XCTAssertEqual(server.record, edited)
        }
        XCTAssertFalse(ReminderUndo.mayDeleteRecord(savedVersion: nil, currentVersion: nil))
    }

    func testUndoAfterTheReminderWasDeletedRemovesOnlyItsRecord() async throws {
        let family = makeFamilyCompletion()
        var edited = family.record
        edited.notes = "家人写的备注"
        for record in [family.record, edited] {
            let server = UndoServer(family.completed, record)
            server.reminder = nil
            _ = try await server.send(
                expected: family.completed, restored: family.before, record: family.record
            )
            XCTAssertNil(server.reminder)
            XCTAssertEqual(server.record, record == edited ? edited : nil)
        }
    }

    func testEditBeforeTheSaveRefusesTheUndo() async throws {
        let family = makeFamilyCompletion()
        var edited = family.record
        edited.notes = "家人写的备注"
        let server = UndoServer(family.completed, family.record)
        server.before[.save] = { server.edit { server.record = edited } }
        let result = try await server.send(
            expected: family.completed, restored: family.before, record: family.record
        )
        XCTAssertEqual(result, .recordChanged)
        XCTAssertEqual(server.reminder, family.completed)
        XCTAssertEqual(server.record, edited)
    }

    /// Two phones undo at once and the other one is a step ahead.
    func testRecordDeletedMeanwhileCountsAsDone() async throws {
        let family = makeFamilyCompletion()
        for step in [UndoServer.Step.save, .version] {
            let server = UndoServer(family.before, family.record)
            server.before[step] = { server.edit { server.record = nil } }
            let result = try await server.send(
                expected: family.completed, restored: family.before, record: family.record
            )
            XCTAssertNil(result)
            XCTAssertEqual(server.reminder, family.before)
        }
        XCTAssertTrue(FamilySharingService.isUndoConflict(CKError(.unknownItem)))
        XCTAssertTrue(FamilySharingService.isUndoConflict(CKError(.serverRecordChanged)))
        XCTAssertTrue(FamilySharingService.isUndoConflict(CKError(.partialFailure, userInfo: [
            CKPartialErrorsByItemIDKey: [CKRecord.ID(recordName: "a"): CKError(.unknownItem)]
        ])))
        XCTAssertFalse(FamilySharingService.isUndoConflict(CKError(.zoneNotFound)))
        XCTAssertNil(FamilySharingService.syncRecovery(for: ReminderUndoConflict(), location: location))
    }

    /// Both phones complete the same cycle at once. The second completion never
    /// lands, so undoing it must leave the first one alone.
    func testUndoOfACompletionThatDidNotCountIsRefused() {
        let winner = makeFamilyCompletion()
        var loser = winner
        loser.completed.lastCompletedAt = winner.completed.lastCompletedAt! + 2
        loser.record = completionRecord(at: loser.completed.lastCompletedAt!)
        var server = FamilyCopy(reminder: winner.completed, records: [winner.record])
        XCTAssertEqual(server.receive(undo(loser)), .reminderChanged)
        XCTAssertEqual(server.reminder, winner.completed)
        XCTAssertEqual(server.records, [winner.record])
    }

    /// Both records are in the timeline then. Undoing takes back the completion
    /// and this phone's record; the other phone's record stays.
    func testUndoOfASimultaneousCompletionKeepsTheOtherRecord() {
        let first = makeFamilyCompletion()
        let otherRecord = completionRecord(at: first.completed.lastCompletedAt!)
        XCTAssertEqual(
            FamilySharingService.completionStep(
                server: first.completed, base: first.before, desired: first.completed, hasRecord: false
            ),
            .save(reminder: false, record: true)
        )
        var server = FamilyCopy(reminder: first.completed, records: [first.record, otherRecord])
        XCTAssertNil(server.receive(undo(first)))
        XCTAssertEqual(server.reminder, first.before)
        XCTAssertEqual(server.records, [otherRecord])
    }

    func testTwoPhonesUndoingAtOnceBothSucceed() {
        let family = makeFamilyCompletion()
        var server = FamilyCopy(reminder: family.completed, records: [family.record])
        XCTAssertNil(server.receive(undo(family)))
        XCTAssertNil(server.receive(undo(family)))
        XCTAssertEqual(server.reminder, family.before)
    }

    func testUnsentCompletionIsCancelledInTheQueue() async throws {
        let family = makeFamilyCompletion()
        let queue = FamilySharingLocalStore(directory: directory)
        try await queue.enqueue(completion(family))
        let cancelled = try await queue.cancelUnsentCompletion(reversedBy: undo(family))
        XCTAssertTrue(cancelled)
        let remaining = try await queue.pendingCount()
        let afterRelaunch = try await FamilySharingLocalStore(directory: directory).pendingCount()
        XCTAssertEqual(remaining, 0)
        XCTAssertEqual(afterRelaunch, 0)
    }

    /// The migration of an old share has read the completion already and uploads
    /// it, so the undo has to follow instead of cancelling it.
    func testCompletionIsNotCancelledWhileItsShareIsMigrated() async throws {
        let family = makeFamilyCompletion()
        let queue = FamilySharingLocalStore(directory: directory)
        try await queue.enqueue(completion(family))
        await queue.beginMigration(petIDs: [UUID()])
        await queue.beginMigration(petIDs: [petID])
        let duringMigration = try await queue.cancelUnsentCompletion(reversedBy: undo(family))
        XCTAssertFalse(duringMigration)
        try await queue.enqueue(undo(family))
        let kinds = try await queue.allPendingChanges().map(\.kind)
        XCTAssertEqual(kinds, [.completeReminder, .undoReminderCompletion])

        let other = FamilySharingLocalStore(
            directory: directory.appendingPathComponent("other", isDirectory: true)
        )
        let uploadedByMigration = completion(family)
        try await other.enqueue(uploadedByMigration)
        _ = try await other.beginNextUpload()
        await other.beginMigration(petIDs: [petID])
        await other.endMigration(petIDs: [petID])
        // Its own attempt failed offline, but the migration may have sent it.
        await other.markNotSent(uploadedByMigration.id)
        let afterMigration = try await other.cancelUnsentCompletion(reversedBy: undo(family))
        XCTAssertFalse(afterMigration)

        // One made after the migration is still only on this device.
        try await other.markCompleted(uploadedByMigration.id)
        try await other.enqueue(completion(family))
        let madeLater = try await other.cancelUnsentCompletion(reversedBy: undo(family))
        XCTAssertTrue(madeLater)
    }

    func testCompletionThatMayHaveBeenSentIsNotCancelled() async throws {
        let family = makeFamilyCompletion()
        let queue = FamilySharingLocalStore(directory: directory)
        let change = completion(family)
        try await queue.enqueue(change)
        let upload = try await queue.beginNextUpload()
        XCTAssertEqual(upload?.isFirstAttempt, true)
        let whileSending = try await queue.cancelUnsentCompletion(reversedBy: undo(family))
        XCTAssertFalse(whileSending)
        await queue.markNotSent(change.id)
        let afterOfflineFailure = try await queue.cancelUnsentCompletion(reversedBy: undo(family))
        XCTAssertTrue(afterOfflineFailure)

        // A previous launch may have sent it without seeing the reply.
        try await queue.enqueue(change)
        let relaunched = FamilySharingLocalStore(directory: directory)
        let afterRelaunch = try await relaunched.cancelUnsentCompletion(reversedBy: undo(family))
        XCTAssertFalse(afterRelaunch)
        // Failing offline later says nothing about that earlier attempt.
        let retry = try await relaunched.beginNextUpload()
        XCTAssertEqual(retry?.isFirstAttempt, false)
    }

    func testEditsKeepTheirPlaceAroundCompletionsAndUndos() async throws {
        let family = makeFamilyCompletion()
        let queue = FamilySharingLocalStore(directory: directory)
        func renamed(_ reminder: ReminderItem, _ title: String) -> ReminderItem {
            var reminder = reminder
            reminder.title = title
            return reminder
        }
        // Completed, renamed, undone and renamed again, all offline.
        let completedRenamed = renamed(family.completed, "一")
        let restored = renamed(family.before, "一")
        try await queue.enqueue(completion(family))
        try await queue.enqueue(.save(completedRenamed, replacing: family.completed, at: location))
        try await queue.enqueue(.undoCompletion(
            expecting: completedRenamed, restoring: restored, deleting: family.record, at: location
        ))
        try await queue.enqueue(.save(renamed(restored, "二"), replacing: restored, at: location))
        try await queue.enqueue(.save(renamed(restored, "三"), replacing: renamed(restored, "二"), at: location))

        let changes = try await queue.allPendingChanges()
        XCTAssertEqual(changes.map(\.kind), [.completeReminder, .saveReminder, .undoReminderCompletion, .saveReminder])
        var server = FamilyCopy(reminder: family.before, records: [])
        for change in changes { XCTAssertNil(server.receive(change)) }
        XCTAssertEqual(server.reminder, renamed(family.before, "三"))
        XCTAssertTrue(server.records.isEmpty)
    }

    func testDeletingAfterAnUndoKeepsTheEditsItBuildsOn() async throws {
        let family = makeFamilyCompletion()
        let queue = FamilySharingLocalStore(directory: directory)
        var renamed = family.completed
        renamed.title = "一"
        var restored = family.before
        restored.title = "一"
        try await queue.enqueue(completion(family))
        try await queue.enqueue(.save(renamed, replacing: family.completed, at: location))
        try await queue.enqueue(.undoCompletion(
            expecting: renamed, restoring: restored, deleting: family.record, at: location
        ))
        try await queue.enqueue(.delete(restored, at: location))
        let kinds = try await queue.allPendingChanges().map(\.kind)
        XCTAssertEqual(kinds, [.completeReminder, .saveReminder, .undoReminderCompletion, .deleteReminder])

        // Without a completion in between, a delete still replaces the edit.
        let other = makeReminder(due: days(3))
        try await queue.enqueue(.save(other, at: location))
        try await queue.enqueue(.delete(other, at: location))
        let last = try await queue.allPendingChanges().filter { $0.entityID == other.id }.map(\.kind)
        XCTAssertEqual(last, [.deleteReminder])
    }

    /// The reminder was restored but deleting the record failed; the retry only
    /// has the record left to remove.
    func testRetryAfterRestoringOnlyTheReminderFinishesTheUndo() {
        let family = makeFamilyCompletion()
        var server = FamilyCopy(reminder: family.before, records: [family.record])
        XCTAssertNil(server.receive(undo(family)))
        XCTAssertEqual(server.reminder, family.before)
        XCTAssertTrue(server.records.isEmpty)
    }

    /// The family's copy keeps whole seconds only. A completion must still be
    /// recognised after going there and back.
    func testUndoStillMatchesAfterTheSharedFormatDropsFractions() async throws {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        func shared<Value: Codable>(_ value: Value) throws -> Value {
            try decoder.decode(Value.self, from: encoder.encode(value))
        }

        let reminder = makeReminder(due: Date().addingTimeInterval(-3_600.4), lastCompletedAt: Date().addingTimeInterval(-9_999_999.7))
        let env = makeEnvironment([reminder])
        _ = try await env.store.completeReminder(id: reminder.id)
        let completed = env.store.reminders[0]
        let record = env.store.records[0]
        let plan = try await undoPlan(env.store, reminder.id)

        var server = try FamilyCopy(reminder: shared(completed), records: [shared(record)])
        let change = FamilyPendingChange.undoCompletion(
            expecting: completed, restoring: plan.before, deleting: record, at: location
        )
        XCTAssertNil(server.receive(change))
        XCTAssertTrue(server.reminder.hasSameState(as: reminder))
        XCTAssertTrue(server.records.isEmpty)

        // After a refresh this device holds the rounded copy and still knows
        // the completion as its own.
        let snapshot = await ReminderCompletionHistory(directory: directory).snapshot(reminderID: reminder.id)
        let refreshed = try XCTUnwrap(ReminderUndoPlan(
            reminder: shared(completed), records: [shared(record)], reminders: [], snapshot: snapshot
        ))
        XCTAssertEqual(refreshed.dateSource, .known)
        XCTAssertFalse(refreshed.recordWasEdited)
        XCTAssertEqual(completed.lastCompletedAt, try shared(completed).lastCompletedAt)
    }

    func testRefusedUndoCanBeTriedAgain() async throws {
        let family = makeFamilyCompletion()
        let history = ReminderCompletionHistory(directory: directory)
        await history.remember(ReminderCompletionSnapshot(
            before: family.before, completed: family.completed, record: family.record
        ))
        let queue = FamilySharingLocalStore(directory: directory)
        let store = makeFamilyStore(role: .editor, family: family, history: history, queue: queue)
        let first = await store.reminderUndoPlan(for: family.completed.id, in: store.sharedPets[0])
        try await store.undoReminderCompletion(XCTUnwrap(first), deletingRecord: true, in: store.sharedPets[0])
        let afterUndo = await store.reminderUndoPlan(for: family.completed.id, in: store.sharedPets[0])
        XCTAssertNil(afterUndo)

        // The family's version came back, renamed by someone else.
        var renamed = family.completed
        renamed.title = "家人改的名字"
        store.sharedPets[0].payload.reminders = [renamed]
        store.sharedPets[0].payload.records = [family.record]
        let second = await store.reminderUndoPlan(for: family.completed.id, in: store.sharedPets[0])
        XCTAssertEqual(second?.dateSource, .known)
    }

    /// A page left open while someone else undid the completion.
    func testSavingAnOldPageDoesNotRedoTheCompletion() async throws {
        let family = makeFamilyCompletion()
        let queue = FamilySharingLocalStore(directory: directory)
        let store = makeFamilyStore(
            role: .editor, family: family, history: ReminderCompletionHistory(directory: directory), queue: queue
        )
        store.sharedPets[0].payload.reminders = [family.before]
        var edited = family.completed
        edited.title = "新名字"
        try await store.saveReminder(edited, in: store.sharedPets[0])
        XCTAssertEqual(store.sharedPets[0].reminders[0].title, "新名字")
        XCTAssertEqual(store.sharedPets[0].reminders[0].lastCompletedAt, family.before.lastCompletedAt)
    }

    func testHistoryIsClearedWithThePet() async {
        let family = makeFamilyCompletion()
        let history = ReminderCompletionHistory(directory: directory)
        await history.remember(ReminderCompletionSnapshot(
            before: family.before, completed: family.completed, record: family.record
        ))
        await history.forget(petID: petID)
        let remaining = await ReminderCompletionHistory(directory: directory).completionDates()
        XCTAssertTrue(remaining.isEmpty)
    }

    func testCompletionWithLaterEditsOrAKeptRecordIsNotCancelled() async throws {
        let family = makeFamilyCompletion()
        let queue = FamilySharingLocalStore(directory: directory)
        try await queue.enqueue(completion(family))
        let keepingRecord = FamilyPendingChange.undoCompletion(
            expecting: family.completed, restoring: family.before, deleting: nil, at: location
        )
        let kept = try await queue.cancelUnsentCompletion(reversedBy: keepingRecord)
        XCTAssertFalse(kept)

        var renamed = family.completed
        renamed.title = "新名字"
        try await queue.enqueue(.save(renamed, replacing: family.completed, at: location))
        let edited = try await queue.cancelUnsentCompletion(reversedBy: undo(family))
        XCTAssertFalse(edited)
        let count = try await queue.pendingCount()
        XCTAssertEqual(count, 2)
    }

    /// A refresh that started before the undo writes the record back; the next
    /// one must remove it instead of handing it to the family.
    func testCancelledCompletionIsNotUploadedAsAMissingRecord() async throws {
        let family = makeFamilyCompletion()
        let owned = FamilyShareLocation(zoneName: "owned", zoneOwnerName: "me", databaseScope: .ownerPrivate)
        let queue = FamilySharingLocalStore(directory: directory)
        try await queue.enqueue(.complete(
            family.completed, replacing: family.before, record: family.record, at: owned
        ))
        let cancelled = try await queue.cancelUnsentCompletion(reversedBy: .undoCompletion(
            expecting: family.completed, restoring: family.before, deleting: family.record, at: owned
        ))
        XCTAssertTrue(cancelled)
        try await queue.enqueueMissing([.save(family.record, at: owned)])
        let count = try await queue.pendingCount()
        XCTAssertEqual(count, 0)
    }

    /// The reminder is gone from the shared copy, so the completion uploads only
    /// its record. The undo behind it still has to reach that record, also when
    /// the record or the reminder was edited in between.
    func testUndoStillRunsAfterItsCompletionBecameARecord() async throws {
        let family = makeFamilyCompletion()
        var editedRecord = family.record
        editedRecord.notes = "备注"
        var renamed = family.completed
        renamed.title = "新名字"
        let edits: [[FamilyPendingChange]] = [
            [], [.save(editedRecord, replacing: family.record, at: location)],
            [.save(renamed, replacing: family.completed, at: location)]
        ]
        for (index, edit) in edits.enumerated() {
            let queue = FamilySharingLocalStore(directory: directory.appendingPathComponent("\(index)"))
            let complete = completion(family)
            for change in [complete] + edit + [undo(family)] { try await queue.enqueue(change) }
            let sent = UploadLog()
            let coordinator = FamilySharingUploadCoordinator(store: queue) { change in
                await sent.add(change.kind)
                if change.id == complete.id { throw FamilySharingError.sharedReminderNotFound }
                return nil
            }
            _ = await coordinator.synchronize()
            let kinds = await sent.kinds
            XCTAssertEqual(kinds.last, .undoReminderCompletion)
            XCTAssertTrue(kinds.contains(.saveHealthRecord))
            let count = try await queue.pendingCount()
            XCTAssertEqual(count, 0)
        }
    }

    private actor UploadLog {
        private(set) var kinds: [FamilyPendingChangeKind] = []
        func add(_ kind: FamilyPendingChangeKind) { kinds.append(kind) }
    }

    /// An unshared pet's undo, queued while offline, ends without a word.
    func testUndoForAPetThatIsNotSharedIsDroppedQuietly() async throws {
        let queue = FamilySharingLocalStore(directory: directory)
        let family = makeFamilyCompletion()
        try await queue.enqueue(.undoCompletion(
            expecting: family.completed, restoring: family.before, deleting: family.record,
            at: FamilyShareLocation(zoneName: "owned", zoneOwnerName: "me", databaseScope: .ownerPrivate)
        ))
        let coordinator = FamilySharingUploadCoordinator(store: queue) { _ in
            throw FamilySharingError.sharedPetNotFound
        }
        let attempt = await coordinator.synchronize()
        XCTAssertTrue(attempt.undoRefusals.isEmpty)
        XCTAssertNil(attempt.errorDescription)
        XCTAssertEqual(attempt.remainingCount, 0)
    }

    /// A member who lost access may be invited again, so the undo waits without
    /// holding up other pets.
    func testUndoWaitsWhileAMemberHasNoAccess() async throws {
        let queue = FamilySharingLocalStore(directory: directory)
        let waiting = undo(makeFamilyCompletion())
        try await queue.enqueue(waiting)
        let elsewhere = FamilyShareLocation(zoneName: "b", zoneOwnerName: "b", databaseScope: .shared)
        let other = FamilyPendingChange.save(makeReminder(due: days(2)), at: elsewhere)
        try await queue.enqueue(other)
        let coordinator = FamilySharingUploadCoordinator(store: queue) { change in
            if change.id == waiting.id { throw FamilySharingError.sharedPetNotFound }
            return nil
        }
        let attempt = await coordinator.synchronize()
        XCTAssertTrue(attempt.undoRefusals.isEmpty)
        let remaining = try await queue.allPendingChanges().map(\.id)
        XCTAssertEqual(remaining, [waiting.id])
    }

    /// Undone while nobody shared the pet, then shared again.
    func testInvitingAgainKeepsAnUndo() {
        let family = makeFamilyCompletion()
        let snapshot = ReminderCompletionSnapshot(
            before: family.before, completed: family.completed, record: family.record
        )
        func realign(
            shared: ReminderItem, record: HealthRecord, completions: [ReminderCompletionSnapshot]
        ) -> FamilyShareRealignment {
            FamilyShareRealignment(
                local: makePayload(reminders: [family.before], records: []), localDates: [:],
                shared: makePayload(reminders: [shared], records: [record]), sharedDates: [:],
                completions: completions
            )
        }
        let kept = realign(shared: family.completed, record: family.record, completions: [snapshot])
        XCTAssertEqual(kept.reminders, [family.before])
        XCTAssertEqual(kept.undoneRecordIDs, [family.record.id])
        XCTAssertEqual(kept.sharedOnlyCount, 0)

        // Edited by family, or completed again: nothing is removed.
        var edited = family.record
        edited.notes = "家人写的备注"
        XCTAssertTrue(
            realign(shared: family.completed, record: edited, completions: [snapshot]).undoneRecordIDs.isEmpty
        )
        var again = family.completed
        again.lastCompletedAt = Date() + 60
        let newer = realign(shared: again, record: family.record, completions: [snapshot])
        XCTAssertTrue(newer.reminders.isEmpty)
        XCTAssertTrue(newer.undoneRecordIDs.isEmpty)
        XCTAssertTrue(realign(shared: family.completed, record: family.record, completions: []).reminders.isEmpty)
    }

    func testInvitingAgainKeepsAFamilyDateWhenTakingBackACompletion() {
        let family = makeFamilyCompletion()
        let snapshot = ReminderCompletionSnapshot(
            before: family.before, completed: family.completed, record: family.record
        )
        var edited = family.completed
        edited.dueAt = days(12)
        edited.title = "by the family"
        let result = FamilyShareRealignment(
            local: makePayload(reminders: [family.before], records: []),
            localDates: [family.before.id: Date()],
            shared: makePayload(reminders: [edited], records: [family.record]),
            sharedDates: [family.before.id: days(-1)],
            completions: [snapshot],
            familyEditedIDs: [family.before.id, family.record.id]
        )
        var expected = edited
        expected.lastCompletedAt = family.before.lastCompletedAt
        expected.isEnabled = family.before.isEnabled
        XCTAssertEqual(result.reminders, [expected])
        XCTAssertEqual(result.undecidedCount, 1)
        XCTAssertTrue(result.undoneRecordIDs.isEmpty)
    }

    func testRestoringABackupKeepsTheRecordAQueuedUndoWouldDelete() async throws {
        let family = makeFamilyCompletion()
        let queue = FamilySharingLocalStore(directory: directory)
        try await queue.enqueue(undo(family))
        try await queue.forgetDeletions(ofRestored: [petID: [family.record.id]])
        let changes = try await FamilySharingLocalStore(directory: directory).allPendingChanges()
        XCTAssertEqual(changes.map(\.kind), [.undoReminderCompletion])
        XCTAssertNil(changes[0].healthRecord)
        XCTAssertEqual(changes[0].reminder, family.before)
    }

    func testOnlyProvablyUnsentErrorsAllowCancelling() {
        XCTAssertTrue(FamilySharingService.provesNothingWasSent(CKError(.networkUnavailable)))
        for code in [CKError.Code.networkFailure, .serviceUnavailable, .serverResponseLost, .serverRecordChanged] {
            XCTAssertFalse(FamilySharingService.provesNothingWasSent(CKError(code)), "\(code)")
        }
        XCTAssertFalse(FamilySharingService.provesNothingWasSent(CancellationError()))
    }

    func testOfflineUndoIsQueuedBehindItsCompletionAndSurvivesRelaunch() async throws {
        let family = makeFamilyCompletion()
        let queue = FamilySharingLocalStore(directory: directory)
        try await queue.enqueue(completion(family))
        try await queue.enqueue(undo(family))
        let changes = try await FamilySharingLocalStore(directory: directory).allPendingChanges()
        XCTAssertEqual(changes.map(\.kind), [.completeReminder, .undoReminderCompletion])

        // Sent in that order, they leave the family's copy as it was.
        var server = FamilyCopy(reminder: family.before, records: [])
        for change in changes { XCTAssertNil(server.receive(change)) }
        XCTAssertEqual(server.reminder, family.before)
        XCTAssertTrue(server.records.isEmpty)
    }

    /// The queue's own loop: a refusal is reported and does not hold up others,
    /// and only an attempt that never left the device can still be cancelled.
    func testSynchronizingReportsRefusalsAndRemembersWhatWasSent() async throws {
        let refused = makeFamilyCompletion()
        let accepted = makeFamilyCompletion()
        let queue = FamilySharingLocalStore(directory: directory)
        let first = undo(refused)
        try await queue.enqueue(first)
        try await queue.enqueue(undo(accepted))
        let coordinator = FamilySharingUploadCoordinator(store: queue) { change in
            change.id == first.id ? .reminderChanged : nil
        }
        let attempt = await coordinator.synchronize()
        XCTAssertEqual(attempt.undoRefusals.map(\.changeID), [first.id])
        XCTAssertEqual(attempt.undoRefusals.map(\.reason), [.reminderChanged])
        XCTAssertEqual(attempt.remainingCount, 0)

        for (code, canCancel) in [(CKError.Code.networkUnavailable, true), (.serverResponseLost, false)] {
            let family = makeFamilyCompletion()
            try await queue.enqueue(completion(family))
            let failing = FamilySharingUploadCoordinator(store: queue) { _ in throw CKError(code) }
            _ = await failing.synchronize()
            let cancelled = try await queue.cancelUnsentCompletion(reversedBy: undo(family))
            XCTAssertEqual(cancelled, canCancel, "\(code)")
        }
    }

    func testQueuedUndoIsShownOverTheFamilyCopyOnlyWhileItWouldApply() {
        let family = makeFamilyCompletion()
        let payload = makePayload(reminders: [family.completed], records: [family.record])
        let merged = FamilySharingStore.applyingUndo(undo(family), to: payload)
        XCTAssertEqual(merged.reminders, [family.before])
        XCTAssertTrue(merged.records.isEmpty)
        XCTAssertEqual(FamilySharingStore.applyingUndo(undo(family), to: merged), merged)

        var edited = family.completed
        edited.title = "家人改的名字"
        let changed = makePayload(reminders: [edited], records: [family.record])
        XCTAssertEqual(FamilySharingStore.applyingUndo(undo(family), to: changed), changed)
    }

    /// Everything the family receives is an ordinary reminder that any earlier
    /// version can read, and an edit such a version made meanwhile does not
    /// bring the completion back.
    func testOlderVersionsSeeAnOrdinaryEdit() throws {
        let family = makeFamilyCompletion()
        let json = try XCTUnwrap(
            JSONSerialization.jsonObject(with: JSONEncoder().encode(family.before)) as? [String: Any]
        )
        XCTAssertEqual(
            Set(json.keys),
            ["id", "petID", "title", "kind", "dueAt", "scheduleType", "intervalValue", "advanceDays",
             "isEnabled", "lastCompletedAt"]
        )
        var edited = family.completed
        edited.title = "旧版本改的名字"
        let merged = FamilySharingService.mergingReminderChange(
            server: family.before, desired: edited, base: family.completed
        )
        XCTAssertEqual(merged.title, "旧版本改的名字")
        XCTAssertEqual(merged.lastCompletedAt, family.before.lastCompletedAt)
        XCTAssertEqual(merged.dueAt, family.before.dueAt)
    }

    func testOnlyTheCompleterMayUndoInAPetSharedWithThem() async throws {
        for role in [FamilyAccessRole.editor, .viewer] {
            for completedHere in [true, false] {
                let family = makeFamilyCompletion()
                let history = ReminderCompletionHistory(directory: directory.appendingPathComponent(UUID().uuidString))
                if completedHere {
                    await history.remember(ReminderCompletionSnapshot(
                        before: family.before, completed: family.completed, record: family.record
                    ))
                }
                let store = makeFamilyStore(role: role, family: family, history: history)
                let sharedPet = store.sharedPets[0]
                let flow = ReminderCompletionFlow()
                flow.setOwnCompletions(await store.completionsMadeHere())
                let isAllowed = role == .editor && completedHere
                XCTAssertEqual(flow.offersUndo(family.completed, sharedPet: sharedPet), isAllowed)
                let plan = await store.reminderUndoPlan(for: family.completed.id, in: sharedPet)
                XCTAssertEqual(plan != nil, isAllowed)
                if isAllowed { continue }

                // Asking without the button changes nothing either.
                let forged = try XCTUnwrap(ReminderUndoPlan(
                    reminder: family.completed, records: [family.record], reminders: [], snapshot: nil
                ))
                do {
                    try await store.undoReminderCompletion(forged, deletingRecord: true, in: sharedPet)
                    XCTFail("\(role) undid a completion")
                } catch { }
                XCTAssertEqual(store.sharedPets[0].reminders, [family.completed])
                XCTAssertEqual(store.sharedPets[0].records, [family.record])
            }
        }
        // The owner's pets are not shared pets on the owner's own phone.
        XCTAssertTrue(ReminderCompletionFlow().offersUndo(makeFamilyCompletion().completed, sharedPet: nil))
    }

    func testSomeoneRemovedFromTheShareCannotUndo() async throws {
        let family = makeFamilyCompletion()
        let history = ReminderCompletionHistory(directory: directory)
        await history.remember(ReminderCompletionSnapshot(
            before: family.before, completed: family.completed, record: family.record
        ))
        let store = makeFamilyStore(role: .editor, family: family, history: history)
        let sharedPet = store.sharedPets[0]
        let found = await store.reminderUndoPlan(for: family.completed.id, in: sharedPet)
        let plan = try XCTUnwrap(found)
        store.sharedPets = []
        do {
            try await store.undoReminderCompletion(plan, deletingRecord: true, in: sharedPet)
            XCTFail("Undo went through after the share ended")
        } catch {
            XCTAssertEqual(error as? FamilySharingError, .sharedPetNotFound)
        }

        // An undo already queued is dropped with the rest of that share's queue.
        let queue = FamilySharingLocalStore(directory: directory)
        try await queue.enqueue(undo(family))
        XCTAssertNotNil(FamilySharingService.syncRecovery(for: CKError(.zoneNotFound), location: location))
        try await queue.discardPendingChanges(at: location, removingCachedPet: true)
        let count = try await queue.pendingCount()
        XCTAssertEqual(count, 0)
    }

    func testUndoOnASharedPetGoesThroughTheQueue() async throws {
        let family = makeFamilyCompletion()
        let history = ReminderCompletionHistory(directory: directory)
        await history.remember(ReminderCompletionSnapshot(
            before: family.before, completed: family.completed, record: family.record
        ))
        let queue = FamilySharingLocalStore(directory: directory)
        try await queue.enqueue(completion(family))
        let store = makeFamilyStore(role: .editor, family: family, history: history, queue: queue)
        let sharedPet = store.sharedPets[0]
        let found = await store.reminderUndoPlan(for: family.completed.id, in: sharedPet)
        try await store.undoReminderCompletion(XCTUnwrap(found), deletingRecord: true, in: sharedPet)
        XCTAssertEqual(store.sharedPets[0].reminders, [family.before])
        XCTAssertTrue(store.sharedPets[0].records.isEmpty)
        // The completion had not left the phone, so nothing is sent at all.
        let count = try await queue.pendingCount()
        XCTAssertEqual(count, 0)
    }

    // MARK: Early completions

    func testEarlyCompletionThresholds() {
        func asks(_ dueInDays: Int, _ schedule: ScheduleType, _ interval: Int?) -> Bool {
            EarlyReminderCompletion.needsConfirmation(
                makeReminder(due: days(dueInDays), schedule: schedule, interval: interval)
            )
        }
        XCTAssertFalse(asks(-5, .calendarMonths, 1))
        XCTAssertFalse(asks(0, .intervalDays, 1))
        XCTAssertTrue(asks(1, .intervalDays, 1))
        XCTAssertFalse(asks(1, .intervalDays, 7))
        XCTAssertTrue(asks(2, .intervalDays, 7))
        XCTAssertFalse(asks(3, .intervalDays, 8))
        XCTAssertTrue(asks(4, .intervalDays, 8))
        XCTAssertFalse(asks(3, .calendarMonths, 1))
        XCTAssertTrue(asks(4, .calendarMonths, 1))
        XCTAssertFalse(asks(3, .oneOff, nil))
        XCTAssertTrue(asks(4, .oneOff, nil))
    }

    func testSameMomentMeansTheSameStoredSecond() {
        func at(_ seconds: Double) -> Date { Date(timeIntervalSince1970: 1_800_000_000 + seconds) }
        XCTAssertTrue(Date.isSameMoment(at(0), at(0.999)))
        XCTAssertFalse(Date.isSameMoment(at(0.8), at(1)))
        XCTAssertFalse(Date.isSameMoment(at(0), at(1)))
        // Rounding noise around a whole second.
        XCTAssertTrue(Date.isSameMoment(at(0.9999), at(1)))
        XCTAssertTrue(Date.isSameMoment(nil, nil))
        XCTAssertFalse(Date.isSameMoment(at(0), nil))
    }

    func testAReminderIsWorkedOnOnceAtATime() {
        let id = UUID()
        XCTAssertTrue(ReminderActivity.shared.begin(id))
        XCTAssertFalse(ReminderActivity.shared.begin(id))
        ReminderActivity.shared.end(id)
        XCTAssertTrue(ReminderActivity.shared.begin(id))
        ReminderActivity.shared.end(id)
    }

    func testQuickUndoLastsADay() {
        XCTAssertTrue(makeReminder(due: days(30), lastCompletedAt: hours(-23)).offersQuickUndo())
        XCTAssertFalse(makeReminder(due: days(30), lastCompletedAt: hours(-25)).offersQuickUndo())
        XCTAssertFalse(makeReminder(due: days(30)).offersQuickUndo())
    }

    // MARK: Copy and colour

    func testStatusSaysWhichOneIsDone() {
        let now = calendar.date(from: DateComponents(year: 2026, month: 12, day: 24, hour: 9))!
        func done(_ day: Int) -> String {
            ReminderText.completed(
                calendar.date(from: DateComponents(year: 2026, month: 12, day: day, hour: 8))!,
                now: now, calendar: calendar
            )
        }
        XCTAssertEqual(done(24), L10n.string("undo.status.today"))
        XCTAssertEqual(done(23), L10n.string("undo.status.yesterday"))
        XCTAssertTrue(done(20).contains("20"))
        let nextMonth = calendar.date(from: DateComponents(year: 2027, month: 1, day: 23, hour: 7))!
        let nextYear = calendar.date(from: DateComponents(year: 2027, month: 12, day: 23, hour: 7))!
        XCTAssertFalse(ReminderText.day(nextMonth, now: now).contains("2027"))
        XCTAssertTrue(ReminderText.day(nextYear, now: now).contains("2027"))
    }

    func testNoTextFallsBackToItsKey() {
        let reminder = makeReminder(due: days(30), lastCompletedAt: hours(-1))
        let texts = [
            ReminderBanner.completed(reminder, nextDueAt: days(30), sharedPetID: nil),
            .completed(reminder, nextDueAt: nil, sharedPetID: nil), .undone(reminder),
            .refused(.reminderChanged), .refused(.recordChanged), .refused(.recordKept)
        ].flatMap { [$0.message, $0.announcement] } + [ReminderText.spokenStatus(reminder, includesRepeat: true)]
        for text in texts {
            XCTAssertFalse(text.contains("undo."), text)
            XCTAssertFalse(text.contains("%"), text)
        }
    }

    func testBannerIsReadableInEveryTheme() {
        for theme in AppColorTheme.allCases {
            for style in [UIUserInterfaceStyle.light, .dark] {
                let color = UIColor(ReminderPalette.banner(theme))
                    .resolvedColor(with: UITraitCollection(userInterfaceStyle: style))
                XCTAssertGreaterThanOrEqual(ReminderPalette.contrastWithWhite(color), 4.5, "\(theme)")
                // The undo button lies on it with 18% white.
                var red: CGFloat = 0, green: CGFloat = 0, blue: CGFloat = 0
                color.getRed(&red, green: &green, blue: &blue, alpha: nil)
                let button = UIColor(
                    red: red * 0.82 + 0.18, green: green * 0.82 + 0.18, blue: blue * 0.82 + 0.18, alpha: 1
                )
                XCTAssertGreaterThanOrEqual(ReminderPalette.contrastWithWhite(button), 4.5, "\(theme) button")
            }
        }
    }

    // MARK: Helpers

    private struct Environment {
        let store: AppStore
        let reminders: ReminderStub
        let records: RecordStub
        let notifications: NotificationStub
    }

    private func makeEnvironment(_ reminders: [ReminderItem]) -> Environment {
        let reminderStub = ReminderStub(reminders)
        let recordStub = RecordStub()
        let notifications = NotificationStub()
        return Environment(
            store: AppStore(
                selectedPetID: petID, pets: [Pet(id: petID, name: "测试宠物", species: .cat)],
                reminders: reminders, records: [], hospitals: [],
                healthRecordRepository: recordStub, reminderRepository: reminderStub,
                notificationScheduler: notifications,
                completionHistory: ReminderCompletionHistory(directory: directory)
            ),
            reminders: reminderStub, records: recordStub, notifications: notifications
        )
    }

    private func firstAlert(_ reminder: ReminderItem) -> Date? {
        ReminderNotificationPlanner.plan(for: [reminder], petNames: [petID: "测试宠物"]).notifications.map(\.alertAt).min()
    }

    private func undoPlan(_ store: AppStore, _ id: UUID) async throws -> ReminderUndoPlan {
        let plan = await store.reminderUndoPlan(for: id)
        return try XCTUnwrap(plan)
    }

    private func makeReminder(
        due: Date, schedule: ScheduleType = .calendarMonths, interval: Int? = 1, lastCompletedAt: Date? = nil
    ) -> ReminderItem {
        ReminderItem(
            id: UUID(), petID: petID, title: "体内驱虫", kind: .internalDeworming, dueAt: due,
            scheduleType: schedule, intervalValue: interval, advanceDays: [1, 0], lastCompletedAt: lastCompletedAt
        )
    }

    private func completionRecord(at date: Date) -> HealthRecord {
        HealthRecord(
            id: UUID(), petID: petID, kind: .internalDeworming, title: "体内驱虫", occurredAt: date,
            notes: HealthRecord.reminderCompletionNoteMarker
        )
    }

    private typealias FamilyCompletion = (before: ReminderItem, completed: ReminderItem, record: HealthRecord)

    private func makeFamilyCompletion() -> FamilyCompletion {
        let before = makeReminder(due: days(-1), lastCompletedAt: days(-32))
        var completed = before
        completed.lastCompletedAt = hours(-1)
        completed.dueAt = days(30)
        return (before, completed, completionRecord(at: hours(-1)))
    }

    private func completion(_ family: FamilyCompletion) -> FamilyPendingChange {
        .complete(family.completed, replacing: family.before, record: family.record, at: location)
    }

    private func undo(_ family: FamilyCompletion) -> FamilyPendingChange {
        .undoCompletion(
            expecting: family.completed, restoring: family.before, deleting: family.record, at: location
        )
    }

    /// Stands in for the family's CloudKit zone. It applies the app's own
    /// decisions; CloudKit's conflict detection itself is not covered here.
    private struct FamilyCopy {
        var reminder: ReminderItem
        var records: [HealthRecord]
        mutating func receive(_ change: FamilyPendingChange) -> ReminderUndoRefusal? {
            if change.kind == .completeReminder {
                guard reminder.lastCompletedAt == change.baseReminder!.lastCompletedAt else { return nil }
                reminder = change.reminder!
                records.append(change.healthRecord!)
                return nil
            }
            if change.kind == .saveReminder {
                reminder = FamilySharingService.mergingReminderChange(
                    server: reminder, desired: change.reminder!, base: change.baseReminder
                )
                return nil
            }
            switch ReminderUndo.resolve(
                server: reminder, expected: change.baseReminder!, restored: change.reminder!,
                seenRecord: change.healthRecord,
                serverRecord: records.first { $0.id == change.healthRecord?.id }
            ) {
            case .refused(let refusal):
                return refusal
            case .apply(let deletes), .alreadyDone(let deletes):
                reminder = change.reminder!
                if deletes { records.removeAll { $0.id == change.healthRecord?.id } }
                return nil
            }
        }
    }

    private let location = FamilyShareLocation(
        zoneName: "test-zone", zoneOwnerName: "tester", databaseScope: .shared
    )

    private func makePayload(reminders: [ReminderItem], records: [HealthRecord]) -> FamilyPetSharePayload {
        FamilyPetSharePayload(
            exportedAt: reference, pet: Pet(id: petID, name: "测试", species: .cat),
            records: records, reminders: reminders
        )
    }

    private func makeFamilyStore(
        role: FamilyAccessRole,
        family: FamilyCompletion,
        history: ReminderCompletionHistory,
        queue: FamilySharingLocalStore = .shared
    ) -> FamilySharingStore {
        let store = FamilySharingStore(restoredSharedPets: [], completionHistory: history, localStore: queue)
        store.sharedPets = [FamilySharedPet(
            location: location, ownerName: "测试家人", role: role,
            payload: makePayload(reminders: [family.completed], records: [family.record])
        )]
        return store
    }

    private let reference = Date(timeIntervalSinceReferenceDate: (Date().timeIntervalSinceReferenceDate).rounded())
    private func hours(_ value: Int) -> Date { reference.addingTimeInterval(Double(value) * 3_600) }
    private func days(_ value: Int, from date: Date? = nil) -> Date {
        calendar.date(byAdding: .day, value: value, to: date ?? reference)!
    }
}

private actor ReminderStub: ReminderRepository {
    private(set) var values: [UUID: ReminderItem]

    init(_ reminders: [ReminderItem]) {
        values = Dictionary(uniqueKeysWithValues: reminders.map { ($0.id, $0) })
    }

    func listReminders(petID: UUID) async throws -> [ReminderItem] { values.values.filter { $0.petID == petID } }
    func save(_ reminder: ReminderItem) async throws { values[reminder.id] = reminder }
    func delete(reminderID: UUID) async throws { values[reminderID] = nil }
    func deleteAll(petID: UUID) async throws { values = values.filter { $0.value.petID != petID } }
    func purgeLegacySoftDeletedEntities() async throws { }
}

private actor RecordStub: HealthRecordRepository {
    struct Failure: Error { }
    private(set) var values: [UUID: HealthRecord] = [:]
    private var deletesFail = false

    func failDeletes() { deletesFail = true }
    func listRecords(petID: UUID) async throws -> [HealthRecord] { values.values.filter { $0.petID == petID } }
    func listRecords(petID: UUID, includingAttachmentData: Bool) async throws -> [HealthRecord] {
        values.values.filter { $0.petID == petID }
    }
    func record(id: UUID) async throws -> HealthRecord? { values[id] }
    func save(_ record: HealthRecord) async throws { values[record.id] = record }
    func delete(recordID: UUID) async throws {
        if deletesFail { throw Failure() }
        values[recordID] = nil
    }
    func deleteAll(petID: UUID) async throws { values = values.filter { $0.value.petID != petID } }
    func purgeLegacySoftDeletedEntities() async throws { }
}

private actor NotificationStub: ReminderNotificationScheduling {
    private(set) var scheduled: [UUID: Date] = [:]

    func requestAuthorization() async -> Bool { true }
    func replaceAllNotifications(with notifications: [PlannedReminderNotification]) async throws {
        // Several alerts per reminder; the one on the due date stands for it.
        scheduled = Dictionary(
            notifications.map { ($0.reminderID, $0.alertAt) }, uniquingKeysWith: { min($0, $1) }
        )
    }
}
