import XCTest
@testable import Zoji

/// Moving a completion to another day, alone and in a family. Fictional data only.
@MainActor
final class ReminderMoveTests: XCTestCase {
    private let petID = UUID()
    private let calendar = Calendar.current
    private var directory: URL!
    private let location = FamilyShareLocation(zoneName: "z", zoneOwnerName: "o", databaseScope: .shared)
    private let now = Date.completionTime()

    override func setUp() async throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    }

    override func tearDown() async throws { try? FileManager.default.removeItem(at: directory) }

    func testAQueuedCompletionIsRewrittenInPlace() async throws {
        let case_ = makeCase()
        let queue = FamilySharingLocalStore(directory: directory)
        try await queue.enqueue(case_.completion)
        let rewritten = try await queue.moveUnsentCompletion(case_.move)
        XCTAssertTrue(rewritten)
        let changes = try await queue.allPendingChanges()
        XCTAssertEqual(changes.map(\.kind), [.completeReminder])
        XCTAssertEqual(changes[0].reminder?.lastCompletedAt, case_.moved.lastCompletedAt)
        XCTAssertEqual(changes[0].healthRecord?.occurredAt, case_.moved.lastCompletedAt)
        XCTAssertEqual(changes[0].baseReminder, case_.before)
    }

    func testACompletionThatMayHaveBeenSentIsFollowedByAMove() async throws {
        let case_ = makeCase()
        let queue = FamilySharingLocalStore(directory: directory)
        try await queue.enqueue(case_.completion)
        _ = try await queue.beginNextUpload()
        let rewritten = try await queue.moveUnsentCompletion(case_.move)
        XCTAssertFalse(rewritten)
        try await queue.enqueue(case_.move)
        // Survives a relaunch, in order.
        let changes = try await FamilySharingLocalStore(directory: directory).allPendingChanges()
        XCTAssertEqual(changes.map(\.kind), [.completeReminder, .moveReminderCompletion])
        XCTAssertEqual(changes[1].baseHealthRecord?.id, case_.record.id)
    }

    /// Someone else did it first, so this phone's completion was dropped on the
    /// server. Moving it must not bring it back as a second record.
    func testAMoveNeverTouchesSomeoneElsesCompletion() {
        let case_ = makeCase()
        var theirs = case_.before
        theirs.lastCompletedAt = now.addingTimeInterval(-3_600)
        theirs.dueAt = day(29)
        XCTAssertEqual(resolve(case_, server: theirs, record: nil), .refused)
        let payload = payload([theirs], [])
        let shown = FamilySharingStore.applyingMove(case_.move, to: payload)
        XCTAssertEqual(shown.reminders, [theirs])
        XCTAssertTrue(shown.records.isEmpty)
    }

    func testAMoveAppliesOnceAndRetriesAreHarmless() {
        let case_ = makeCase()
        XCTAssertEqual(resolve(case_, server: case_.completed, record: case_.record), .apply)
        XCTAssertEqual(resolve(case_, server: case_.moved, record: case_.movedRecord), .alreadyDone)
        XCTAssertEqual(resolve(case_, server: case_.completed, record: nil), .refused)
        var edited = case_.record
        edited.notes = "家人补的备注"
        XCTAssertEqual(resolve(case_, server: case_.completed, record: edited), .refused)

        let shown = FamilySharingStore.applyingMove(case_.move, to: payload([case_.completed], [case_.record]))
        XCTAssertEqual(shown.reminders, [case_.moved])
        XCTAssertEqual(shown.records.map(\.occurredAt), [case_.movedRecord.occurredAt])
    }

    func testACaregiverMovesOnlyTheirOwnCompletion() async throws {
        let case_ = makeCase()
        for (role, remembers) in [(FamilyAccessRole.editor, true), (.editor, false), (.viewer, true)] {
            let history = ReminderCompletionHistory(directory: directory.appendingPathComponent(UUID().uuidString))
            if remembers { await history.remember(case_.snapshot) }
            let store = FamilySharingStore(
                restoredSharedPets: [], completionHistory: history,
                localStore: FamilySharingLocalStore(directory: directory.appendingPathComponent(UUID().uuidString))
            )
            store.sharedPets = [FamilySharedPet(
                location: location, ownerName: "o", role: role, payload: payload([case_.completed], [case_.record])
            )]
            let changed = try? await store.changeReminderCompletion(
                case_.plan, to: case_.moved.lastCompletedAt!, in: store.sharedPets[0]
            )
            XCTAssertEqual(changed != nil, role == .editor && remembers)
            XCTAssertEqual(store.sharedPets[0].records.count, 1)
        }
    }

    func testARecordOfAnotherReminderIsNeverTaken() {
        let case_ = makeCase()
        var other = case_.record
        other.title = "体外驱虫"
        let plan = ReminderUndoPlan(
            reminder: case_.completed, records: [other], reminders: [case_.completed], snapshot: nil
        )
        XCTAssertNil(plan?.record)
        let both = ReminderUndoPlan(
            reminder: case_.completed, records: [other, case_.record], reminders: [case_.completed], snapshot: nil
        )
        // Two in the same second: 1.1.0 stopped guessing, and so does a change of day.
        XCTAssertNil(both?.record)
        XCTAssertEqual(both?.recordIsAmbiguous, true)
    }

    func testADateEditedAfterCompletingSurvivesMovingAndUndoing() throws {
        let case_ = makeCase()
        var edited = case_.completed
        edited.dueAt = day(50)
        let move = try case_.plan.moving(edited, to: case_.moved.lastCompletedAt!)
        XCTAssertEqual(move.reminder.dueAt, day(50))
        let undone = ReminderUndo.restoring(move.reminder, completed: move.snapshot.completed, before: move.snapshot.before)
        XCTAssertEqual(undone?.dueAt, day(50))
    }

    /// Notes added to the record still count as an edit after the day was changed.
    func testUndoAfterAMoveStillAsksAboutAnEditedRecord() throws {
        let case_ = makeCase()
        for edits in [true, false] {
            var record = case_.record
            if edits { record.notes = "加了备注" }
            let plan = try XCTUnwrap(ReminderUndoPlan(
                reminder: case_.completed, records: [record], reminders: [case_.completed], snapshot: case_.snapshot
            ))
            // Renamed in between: that is no edit of the record.
            var renamed = case_.completed
            renamed.title = "新名字"
            let move = try plan.moving(renamed, to: case_.moved.lastCompletedAt!)
            XCTAssertEqual(move.reminder.title, "新名字")
            record.occurredAt = case_.moved.lastCompletedAt!
            let again = try XCTUnwrap(ReminderUndoPlan(
                reminder: move.reminder, records: [record], reminders: [move.reminder], snapshot: move.snapshot
            ))
            XCTAssertEqual(again.recordWasEdited, edits)
            XCTAssertEqual(again.record?.id, record.id)
        }
    }

    func testAPickedMonthlyDateSurvivesTwoMovesAndUndo() throws {
        let due = day(0)
        let before = ReminderItem(
            id: UUID(), petID: petID, title: "驱虫", kind: .internalDeworming, dueAt: due,
            scheduleType: .calendarMonths, intervalValue: 1
        )
        let done = ReminderCompletionRule.complete(before, at: now)
        var current = done.reminder
        let picked = calendar.date(byAdding: .day, value: 5, to: done.reminder.dueAt)!
        current.dueAt = picked
        var snapshot = ReminderCompletionSnapshot(before: before, completed: done.reminder, record: done.record)
        for back in [1, 2] {
            let plan = try XCTUnwrap(ReminderUndoPlan(
                reminder: current, records: [done.record], reminders: [current], snapshot: snapshot
            ))
            let move = try plan.moving(current, to: calendar.date(byAdding: .day, value: -back, to: now)!)
            current = move.reminder
            snapshot = move.snapshot
            XCTAssertEqual(current.dueAt, picked)
        }
        let undone = ReminderUndo.restoring(current, completed: snapshot.completed, before: snapshot.before)
        XCTAssertEqual(undone?.dueAt, picked)
    }

    /// Made on another device: the old date is worked out, and stays marked so.
    func testAWorkedOutDateIsNeverTakenForCertain() throws {
        let case_ = makeCase()
        let plan = try XCTUnwrap(ReminderUndoPlan(
            reminder: case_.completed, records: [case_.record], reminders: [case_.completed], snapshot: nil
        ))
        XCTAssertNotEqual(plan.dateSource, .known)
        let move = try plan.moving(case_.completed, to: case_.moved.lastCompletedAt!)
        let again = ReminderUndoPlan(
            reminder: move.reminder, records: [case_.movedRecord], reminders: [move.reminder], snapshot: move.snapshot
        )
        XCTAssertNotEqual(again?.dateSource, .known)
    }

    func testAFinishedOneOffGivenANewDateStaysOpenWhenMoved() throws {
        let before = ReminderItem(id: UUID(), petID: petID, title: "复诊", kind: .medicalVisit, dueAt: day(0))
        let done = ReminderCompletionRule.complete(before, at: now)
        XCTAssertTrue(done.reminder.staysFinished(as: .oneOff, dueAt: done.reminder.dueAt))
        XCTAssertFalse(done.reminder.staysFinished(as: .oneOff, dueAt: day(7)))
        var current = done.reminder
        current.dueAt = day(7)
        current.isEnabled = true
        let plan = try XCTUnwrap(ReminderUndoPlan(
            reminder: current, records: [done.record], reminders: [current],
            snapshot: ReminderCompletionSnapshot(before: before, completed: done.reminder, record: done.record)
        ))
        let moved = try plan.moving(current, to: calendar.date(byAdding: .day, value: -1, to: now)!).reminder
        XCTAssertTrue(moved.isEnabled)
        XCTAssertEqual(moved.dueAt, day(7))
    }

    func testRecordEditsKeepTheirPlaceAroundAMove() async throws {
        let case_ = makeCase()
        let queue = FamilySharingLocalStore(directory: directory)
        func edit(_ notes: String) -> FamilyPendingChange {
            var record = case_.record
            record.notes = notes
            return .save(record, replacing: case_.record, at: location)
        }
        try await queue.enqueue(edit("一"))
        try await queue.enqueue(edit("二"))
        try await queue.enqueue(case_.move)
        try await queue.enqueue(edit("三"))
        try await queue.enqueue(edit("四"))
        let changes = try await queue.allPendingChanges()
        XCTAssertEqual(changes.map(\.kind), [.saveHealthRecord, .moveReminderCompletion, .saveHealthRecord])
        XCTAssertEqual(changes.map { $0.healthRecord?.notes }, ["二", case_.movedRecord.notes, "四"])
    }

    // MARK: Helpers

    private struct Case {
        let before, completed, moved: ReminderItem
        let record, movedRecord: HealthRecord
        let plan: ReminderUndoPlan
        let completion, move: FamilyPendingChange
        var snapshot: ReminderCompletionSnapshot {
            ReminderCompletionSnapshot(before: before, completed: completed, record: record)
        }
    }

    private func makeCase() -> Case {
        let before = ReminderItem(
            id: UUID(), petID: petID, title: "体内驱虫", kind: .internalDeworming, dueAt: day(0),
            scheduleType: .intervalDays, intervalValue: 30, lastCompletedAt: day(-30)
        )
        let outcome = ReminderCompletionRule.complete(before, at: now)
        let plan = ReminderUndoPlan(
            reminder: outcome.reminder, records: [outcome.record], reminders: [outcome.reminder],
            snapshot: ReminderCompletionSnapshot(before: before, completed: outcome.reminder, record: outcome.record)
        )!
        let yesterday = ReminderCompletionRule.completionTime(on: calendar.date(byAdding: .day, value: -1, to: now)!)
        let moved = try! plan.moving(outcome.reminder, to: yesterday).reminder
        let movedRecord = plan.movedRecord(to: yesterday)!
        return Case(
            before: before, completed: outcome.reminder, moved: moved, record: outcome.record,
            movedRecord: movedRecord, plan: plan,
            completion: .complete(outcome.reminder, replacing: before, record: outcome.record, at: location),
            move: .moveCompletion(
                expecting: outcome.reminder, to: moved, seen: outcome.record, moved: movedRecord, at: location
            )
        )
    }

    private func resolve(_ case_: Case, server: ReminderItem, record: HealthRecord?) -> ReminderUndo.MoveResolution {
        ReminderUndo.resolveMove(
            server: server, expected: case_.completed, moved: case_.moved,
            seenRecord: case_.record, movedRecord: case_.movedRecord, serverRecord: record
        )
    }

    private func payload(_ reminders: [ReminderItem], _ records: [HealthRecord]) -> FamilyPetSharePayload {
        FamilyPetSharePayload(pet: Pet(id: petID, name: "测试", species: .cat), records: records, reminders: reminders)
    }

    private func day(_ offset: Int) -> Date {
        calendar.date(byAdding: .day, value: offset, to: calendar.startOfDay(for: now))!.addingTimeInterval(9 * 3_600)
    }
}
