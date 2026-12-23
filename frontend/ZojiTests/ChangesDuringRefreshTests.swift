import SwiftData
import XCTest
@testable import Zoji

/// What is ticked off, edited or deleted while the family's copy is being read
/// or applied must not go back to how that older copy has it. Fictional data only.
@MainActor
final class ChangesDuringRefreshTests: XCTestCase {
    private let pet = Pet(id: UUID(), name: "啾啾", species: .bird)
    private let location = FamilyShareLocation(zoneName: "z", zoneOwnerName: "o", databaseScope: .ownerPrivate)
    private var directory: URL!

    override func setUp() async throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    }

    override func tearDown() async throws { try? FileManager.default.removeItem(at: directory) }

    func testATickMadeAfterTheCopyWasReadStays() async throws {
        let reminder = makeReminder()
        let (store, repositories) = try await makeStore(reminder)
        let copy = payload([reminder])
        let fetchedAt = ContinuousClock.now
        try await store.completeReminder(id: reminder.id)
        let missing = try await store.applyOwnedFamilyPayload(
            copy, zone: zone(copy), fetchedAt: fetchedAt, isRestoreComplete: true
        )
        try await assertCompleted(reminder, in: store, repositories)
        XCTAssertEqual(missing?.recordIDs.count, 1)

        // A copy read later is newer than the tick and applies again.
        let changed = with(store.reminders[0]) { $0.title = "换粮" }
        let latest = payload([changed], store.records)
        _ = try await store.applyOwnedFamilyPayload(latest, zone: zone(latest), isRestoreComplete: true)
        XCTAssertEqual(store.reminders.map(\.title), ["换粮"])
    }

    func testATickMadeWhileTheCopyIsAppliedStays() async throws {
        let reminder = makeReminder()
        let (store, repositories) = try await makeStore(reminder)
        repositories.pets.duringSave = { try? await store.completeReminder(id: reminder.id) }
        let copy = payload([reminder])
        _ = try await store.applyOwnedFamilyPayload(copy, zone: zone(copy), isRestoreComplete: true)
        try await assertCompleted(reminder, in: store, repositories)
    }

    func testAnUndoAndADeletionDuringARefreshStay() async throws {
        let reminder = makeReminder(), other = makeReminder()
        let (store, repositories) = try await makeStore(reminder, other)
        try await store.completeReminder(id: reminder.id)
        let copy = payload(store.reminders, store.records)
        let fetchedAt = ContinuousClock.now
        let plan = await store.reminderUndoPlan(for: reminder.id)
        try await store.undoReminderCompletion(XCTUnwrap(plan), deletingRecord: true)
        try await store.deleteReminder(id: other.id)
        _ = try await store.applyOwnedFamilyPayload(
            copy, zone: zone(copy), fetchedAt: fetchedAt, isRestoreComplete: true
        )
        XCTAssertEqual(store.reminders, [reminder])
        XCTAssertTrue(store.records.isEmpty)
        let stored = try await repositories.reminders.listReminders(petID: pet.id)
        XCTAssertEqual(stored.map(\.lastCompletedAt), [nil])
        let records = try await repositories.records.listRecords(petID: pet.id, includingAttachmentData: false)
        XCTAssertTrue(records.isEmpty)
    }

    func testAWeightAddedDuringARefreshStays() async throws {
        let (store, _) = try await makeStore(makeReminder())
        let copy = payload(store.reminders)
        let fetchedAt = ContinuousClock.now
        try await store.addWeightEntry(petID: pet.id, kilograms: 0.09, measuredAt: Date())
        _ = try await store.applyOwnedFamilyPayload(
            copy, zone: zone(copy), fetchedAt: fetchedAt, isRestoreComplete: true
        )
        XCTAssertEqual(store.pets[0].sortedWeightEntries.map(\.kilograms), [0.09])
    }

    /// What was skipped may contain deletions, so the refresh is not final.
    func testARefreshThatLeavesSomethingOutHearsOfDeletionsAgain() async throws {
        let (store, _) = try await makeStore(makeReminder())
        try await store.addWeightEntry(petID: pet.id, kilograms: 0.09, measuredAt: Date())
        let wrong = try XCTUnwrap(store.pets[0].sortedWeightEntries.first)
        // The family deleted this weight.
        let copy = payload(store.reminders)
        let deleted = FamilyOwnedZoneState(
            location: location, presentRecordNames: copy.reminders.map { "reminder_\($0.id)" }, reportedDeletions: [],
            sharedWeightEntryIDs: [], previous: FamilyZoneCheckpoint(weightEntryIDs: [wrong.id]), changeToken: nil
        )
        let fetchedAt = ContinuousClock.now
        try await store.addWeightEntry(petID: pet.id, kilograms: 0.1, measuredAt: Date())
        let first = try await store.applyOwnedFamilyPayload(
            copy, zone: deleted, fetchedAt: fetchedAt, isRestoreComplete: true
        )
        XCTAssertEqual(first?.leftSomethingOut, true)
        XCTAssertEqual(first?.weightIDs, [])

        let second = try await store.applyOwnedFamilyPayload(copy, zone: deleted, isRestoreComplete: true)
        XCTAssertEqual(second?.leftSomethingOut, false)
        XCTAssertEqual(store.pets[0].sortedWeightEntries.map(\.kilograms), [0.1])
    }

    func testTheCheckpointKeepsTheOlderTokenButNotesTheWeights() async throws {
        let queue = FamilySharingLocalStore(directory: directory)
        let first = UUID(), second = UUID()
        func zone(_ token: UInt8, _ weights: Set<UUID>, _ previous: FamilyZoneCheckpoint?) -> FamilyOwnedZoneState {
            FamilyOwnedZoneState(
                location: location, presentRecordNames: [], reportedDeletions: [],
                sharedWeightEntryIDs: weights, previous: previous, changeToken: Data([token])
            )
        }
        // Nothing older to lose at first.
        try await queue.saveZoneCheckpoint(of: zone(1, [first], nil), for: pet.id, leftSomethingOut: true)
        var saved = try await queue.zoneCheckpoint(for: pet.id)
        XCTAssertEqual(saved?.changeToken, Data([1]))
        try await queue.saveZoneCheckpoint(of: zone(2, [second], saved), for: pet.id, leftSomethingOut: true)
        saved = try await queue.zoneCheckpoint(for: pet.id)
        XCTAssertEqual(saved?.changeToken, Data([1]))
        XCTAssertEqual(saved?.weightEntryIDs, [first, second])
        try await queue.saveZoneCheckpoint(of: zone(3, [second], saved), for: pet.id)
        saved = try await queue.zoneCheckpoint(for: pet.id)
        XCTAssertEqual(saved?.changeToken, Data([3]))
        XCTAssertEqual(saved?.weightEntryIDs, [second])
    }

    func testDeletionsByTheFamilyStillApply() async throws {
        let reminder = makeReminder()
        let (store, _) = try await makeStore(reminder)
        let fetchedAt = ContinuousClock.now
        try await store.completeReminder(id: reminder.id)
        let copy = payload([])
        _ = try await store.applyOwnedFamilyPayload(
            copy, zone: zone(copy, deleted: ["reminder_\(reminder.id)"]), fetchedAt: fetchedAt, isRestoreComplete: true
        )
        XCTAssertTrue(store.reminders.isEmpty)
        // What was done stays in the timeline.
        XCTAssertEqual(store.records.count, 1)
    }

    /// The upload can finish between reading the copy and looking at the queue.
    func testAChangeUploadedDuringTheFetchIsPutOnTopOfTheCopy() async throws {
        let queue = FamilySharingLocalStore(directory: directory)
        let before = makeReminder()
        let outcome = ReminderCompletionRule.complete(before)
        let change = FamilyPendingChange.complete(
            outcome.reminder, replacing: before, record: outcome.record, at: location
        )
        await queue.beginFetch()
        try await queue.enqueue(change)
        try await queue.markCompleted(change.id)
        let missing = try await queue.changesMissingFromFetch()
        XCTAssertEqual(missing.uploaded.map(\.id), [change.id])
        XCTAssertTrue(missing.queued.isEmpty)

        let older = FamilySharingStore.applying(
            uploaded: missing.uploaded, queued: [], to: [shared(payload([before]))]
        )
        XCTAssertEqual(older[0].reminders, [outcome.reminder])
        XCTAssertEqual(older[0].records.map(\.id), [outcome.record.id])

        // The copy has it already, and the family changed the reminder since.
        let edited = with(outcome.reminder) { $0.title = "换粮" }
        let newer = FamilySharingStore.applying(
            uploaded: missing.uploaded, queued: [], to: [shared(payload([edited], [outcome.record]))]
        )
        XCTAssertEqual(newer[0].reminders, [edited])
        XCTAssertEqual(newer[0].records.count, 1)

        await queue.endFetch()
        let afterwards = try await queue.changesMissingFromFetch()
        XCTAssertTrue(afterwards.uploaded.isEmpty)
    }

    /// A migration may still send the completion as it was.
    func testACompletionIsNotRewrittenDuringAMigration() async throws {
        let queue = FamilySharingLocalStore(directory: directory)
        let before = makeReminder()
        let outcome = ReminderCompletionRule.complete(before)
        let moved = ReminderCompletionRule.complete(
            before, at: Date().addingTimeInterval(-86_400), recordID: outcome.record.id
        )
        try await queue.enqueue(.complete(outcome.reminder, replacing: before, record: outcome.record, at: location))
        let move = FamilyPendingChange.moveCompletion(
            expecting: outcome.reminder, to: moved.reminder, seen: outcome.record, moved: moved.record, at: location
        )
        await queue.beginMigration(petIDs: [pet.id])
        var wasRewritten = try await queue.moveUnsentCompletion(move)
        XCTAssertFalse(wasRewritten)
        await queue.endMigration(petIDs: [pet.id])
        wasRewritten = try await queue.moveUnsentCompletion(move)
        XCTAssertFalse(wasRewritten)
    }

    func testTheDayIsNotChangedWhenItIsUnclearWhichRecordBelongsToIt() throws {
        let outcome = ReminderCompletionRule.complete(makeReminder())
        let twin = with(outcome.record) { $0.title = "换水" }
        let plan = try XCTUnwrap(ReminderUndoPlan(
            reminder: outcome.reminder,
            records: [outcome.record, HealthRecord(
                id: UUID(), petID: pet.id, kind: .waterChange, title: twin.title, occurredAt: twin.occurredAt,
                notes: HealthRecord.reminderCompletionNoteMarker
            )],
            reminders: [outcome.reminder], snapshot: nil
        ))
        XCTAssertThrowsError(try plan.moving(outcome.reminder, to: Date().addingTimeInterval(-86_400))) {
            XCTAssertEqual($0 as? ReminderUndoError, .ambiguousRecord)
        }
    }

    // MARK: Helpers

    private struct Repositories {
        let pets: HookedPetRepository
        let records: SwiftDataHealthRecordRepository
        let reminders: SwiftDataReminderRepository
    }

    private func makeStore(_ reminders: ReminderItem...) async throws -> (AppStore, Repositories) {
        let schema = Schema([
            PetEntity.self, HealthRecordEntity.self, HealthRecordAttachmentEntity.self, ReminderRuleEntity.self
        ])
        let container = try ModelContainer(for: schema, configurations: [
            ModelConfiguration(schema: schema, isStoredInMemoryOnly: true, cloudKitDatabase: .none)
        ])
        let repositories = Repositories(
            pets: HookedPetRepository(base: SwiftDataPetRepository(modelContainer: container)),
            records: SwiftDataHealthRecordRepository(modelContainer: container),
            reminders: SwiftDataReminderRepository(modelContainer: container)
        )
        try await repositories.pets.save(pet)
        for reminder in reminders { try await repositories.reminders.save(reminder) }
        let store = AppStore(
            selectedPetID: pet.id, pets: [], reminders: [], records: [], hospitals: [],
            petRepository: repositories.pets, healthRecordRepository: repositories.records,
            reminderRepository: repositories.reminders,
            completionHistory: ReminderCompletionHistory(directory: directory)
        )
        await store.reloadPersistedData()
        XCTAssertEqual(store.reminders.count, reminders.count)
        return (store, repositories)
    }

    private func assertCompleted(
        _ reminder: ReminderItem, in store: AppStore, _ repositories: Repositories
    ) async throws {
        XCTAssertNotNil(store.reminders.first?.lastCompletedAt)
        XCTAssertGreaterThan(try XCTUnwrap(store.reminders.first?.dueAt), reminder.dueAt)
        XCTAssertEqual(store.records.count, 1)
        let stored = try await repositories.reminders.listReminders(petID: pet.id)
        XCTAssertEqual(stored.count, 1)
        XCTAssertNotNil(stored.first?.lastCompletedAt)
    }

    private func makeReminder() -> ReminderItem {
        ReminderItem(
            id: UUID(), petID: pet.id, title: "喂食", kind: .feeding,
            dueAt: Date(timeIntervalSince1970: (Date().timeIntervalSince1970 - 3_600).rounded()),
            scheduleType: .intervalDays, intervalValue: 1, advanceDays: [0]
        )
    }

    private func payload(_ reminders: [ReminderItem], _ records: [HealthRecord] = []) -> FamilyPetSharePayload {
        FamilyPetSharePayload(pet: pet, records: records, reminders: reminders)
    }

    private func shared(_ payload: FamilyPetSharePayload) -> FamilySharedPet {
        FamilySharedPet(location: location, ownerName: nil, role: .owner, payload: payload)
    }

    private func zone(_ payload: FamilyPetSharePayload, deleted: [String] = []) -> FamilyOwnedZoneState {
        FamilyOwnedZoneState(
            location: location,
            presentRecordNames: payload.records.map { "health_\($0.id)" } + payload.reminders.map { "reminder_\($0.id)" },
            reportedDeletions: deleted, sharedWeightEntryIDs: [], previous: nil, changeToken: nil
        )
    }

    private func with<Value>(_ value: Value, _ change: (inout Value) -> Void) -> Value {
        var value = value
        change(&value)
        return value
    }
}

/// Lets something else happen while a pet is being saved.
private final class HookedPetRepository: PetRepository, @unchecked Sendable {
    private let base: SwiftDataPetRepository
    var duringSave: (@MainActor () async -> Void)?

    init(base: SwiftDataPetRepository) { self.base = base }

    func listPets() async throws -> [Pet] { try await base.listPets() }
    func save(_ pet: Pet) async throws {
        await duringSave?()
        try await base.save(pet)
    }
    func delete(petID: UUID) async throws { try await base.delete(petID: petID) }
    func purgeLegacySoftDeletedEntities() async throws { }
    func updateDates(petID: UUID) async throws -> [UUID: Date] { [:] }
    func duplicateCounts() async throws -> DuplicateCounts { DuplicateCounts() }
}
