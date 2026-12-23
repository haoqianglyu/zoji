import SwiftData
import XCTest
@testable import Zoji

/// Opens a database written by version 1.0.3's own code, filled with made-up
/// pets, and checks that nothing is lost on the way to this version.
@MainActor
class UpgradeFrom103Tests: XCTestCase {
    class var appVersion: String { "1.0.3" }
    class var photoByte: UInt8 { 2 }

    private struct Expected: Decodable {
        let pets: [Pet]
        let records: [HealthRecord]
        let reminders: [ReminderItem]
    }

    fileprivate var folder: URL!

    override func setUp() async throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let fixture = try fixture()
        try FileManager.default.copyItem(at: fixture.appendingPathComponent("Zoji-\(Self.appVersion).store"), to: storeURL)
        try FileManager.default.copyItem(
            at: fixture.appendingPathComponent("support"), to: folder.appendingPathComponent(".Zoji-\(Self.appVersion)_SUPPORT")
        )
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: folder)
    }

    func testEverythingIsStillThere() async throws {
        let expected = try expected()
        let store = try makeStore()
        await store.reloadPersistedData()
        XCTAssertNil(store.petPersistenceMessage)
        XCTAssertNil(store.recordPersistenceMessage)
        XCTAssertNil(store.reminderPersistenceMessage)
        XCTAssertEqual(sorted(store.pets), sorted(expected.pets))
        XCTAssertEqual(sorted(store.reminders), sorted(expected.reminders))
        XCTAssertEqual(sorted(store.records.map { $0.withoutAttachmentData() }), sorted(expected.records))

        let withPhoto = try XCTUnwrap(expected.records.first { !$0.attachments.isEmpty })
        let loaded = try await store.healthRecordWithAttachments(id: withPhoto.id)
        let attachments = try XCTUnwrap(loaded).attachments
        XCTAssertEqual(attachments.first { $0.kind == .image }?.data, Data(repeating: Self.photoByte, count: 200_000))
        XCTAssertEqual(attachments.first { $0.kind == .pdf }?.data, Data("%PDF-fake".utf8))
    }

    func testUsingTheNewVersionKeepsTheOldData() async throws {
        let expected = try expected()
        let first = try makeStore()
        await first.reloadPersistedData()
        let monthly = try XCTUnwrap(first.reminders.first { $0.scheduleType == .calendarMonths })
        _ = try await first.completeReminder(id: monthly.id)
        let loaded = await first.reminderUndoPlan(for: monthly.id)
        let plan = try XCTUnwrap(loaded)
        try await first.undoReminderCompletion(plan, deletingRecord: true)
        try await first.addWeightEntry(petID: monthly.petID, kilograms: 4.6, measuredAt: Date())

        let second = try makeStore()
        await second.reloadPersistedData()
        XCTAssertEqual(sorted(second.records.map { $0.withoutAttachmentData() }), sorted(expected.records))
        XCTAssertEqual(sorted(second.reminders), sorted(expected.reminders))
        let before = try XCTUnwrap(expected.pets.first { $0.id == monthly.petID })
        let after = try XCTUnwrap(second.pets.first { $0.id == monthly.petID })
        XCTAssertEqual(after.sortedWeightEntries.dropLast(), before.sortedWeightEntries[...])
        XCTAssertEqual(after.name, before.name)
        XCTAssertEqual(second.pets.count, expected.pets.count)
    }

    func testEveryOldRecordHasAPlaceInTheNewPages() async throws {
        let store = try makeStore()
        await store.reloadPersistedData()
        XCTAssertEqual(store.inactivePets.map(\.name), ["豆包"])
        for pet in store.pets {
            let records = store.records.filter { $0.petID == pet.id }
            let shown = TimelineEntry.entries(for: records).reduce(0) { count, entry in
                switch entry {
                case .record: count + 1
                case .dailyCare(_, let records): count + records.count
                }
            }
            XCTAssertEqual(shown, records.count)
        }
        let active = store.activePets.map { pet in
            SelectedPet.local(pet: pet, records: [], reminders: store.reminders.filter { $0.petID == pet.id })
        }
        // A one-off finished today is listed as well, so there can be more.
        let listed = Set(TodayItem.all(for: active).map(\.reminder.id))
        for reminder in store.reminders where reminder.isEnabled && store.activePets.contains(where: { $0.id == reminder.petID }) {
            XCTAssertTrue(listed.contains(reminder.id), reminder.title)
        }
    }

    /// The App Group would otherwise become the default place, away from the
    /// database every earlier version wrote.
    func testTheDatabaseStaysOutOfTheAppGroup() throws {
        let url = try XCTUnwrap(PersistenceController.shared.container.configurations.first).url
        let folder = try XCTUnwrap(FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first)
        XCTAssertEqual(url.deletingLastPathComponent().standardizedFileURL.path, folder.standardizedFileURL.path)
    }

    /// The ways the new interface changes data, on what the old version wrote.
    func testTheNewWaysOfChangingThingsKeepTheOldData() async throws {
        let expected = try expected()
        let store = try makeStore()
        await store.reloadPersistedData()
        let family = FamilySharingStore(restoredSharedPets: [])
        let monthly = try XCTUnwrap(store.reminders.first { $0.scheduleType == .calendarMonths })
        let pet = try XCTUnwrap(store.selectablePets(using: family).first { $0.pet.id == monthly.petID })

        let form = QuickLogForm(pet: pet, kind: .record(.externalDeworming))
        let isSaved = await form.save(using: RecordWriter(store: store, familyStore: family))
        XCTAssertTrue(isSaved)
        let logged = try XCTUnwrap(store.records.first { record in !expected.records.contains { $0.id == record.id } })

        _ = try await store.completeReminder(id: monthly.id)
        var loaded = await store.reminderUndoPlan(for: monthly.id)
        try await store.changeReminderCompletion(XCTUnwrap(loaded), to: Date().addingTimeInterval(-86_400))
        loaded = await store.reminderUndoPlan(for: monthly.id)
        try await store.undoReminderCompletion(XCTUnwrap(loaded), deletingRecord: true)

        // Changing one old record keeps its files and leaves the others alone.
        let old = try XCTUnwrap(expected.records.first { !$0.attachments.isEmpty })
        let complete = try await store.healthRecordWithAttachments(id: old.id)
        let attachments = try XCTUnwrap(complete).attachments
        try await store.updateHealthRecord(
            id: old.id, kind: old.kind, title: "改过的名字", occurredAt: old.occurredAt, providerName: old.providerName,
            costCents: old.costCents, currencyCode: old.currencyCode, notes: old.notes, attachments: attachments
        )

        let again = try makeStore()
        await again.reloadPersistedData()
        XCTAssertEqual(sorted(again.reminders), sorted(expected.reminders))
        XCTAssertEqual(Set(again.records.map(\.id)), Set(expected.records.map(\.id)).union([logged.id]))
        for record in expected.records where record.id != old.id {
            let stored = try XCTUnwrap(again.records.first { $0.id == record.id })
            XCTAssertEqual(stored.withoutAttachmentData(), record)
        }
        let reread = try await again.healthRecordWithAttachments(id: old.id)
        XCTAssertEqual(reread?.title, "改过的名字")
        XCTAssertEqual(reread?.attachments.map(\.data), attachments.map(\.data))
    }

    // MARK: Helpers

    private var storeURL: URL { folder.appendingPathComponent("Zoji-\(Self.appVersion).store") }

    fileprivate func fixture() throws -> URL {
        try XCTUnwrap(Bundle(for: Self.self).url(forResource: "store-\(Self.appVersion)", withExtension: nil))
    }

    private func expected() throws -> Expected {
        try JSONDecoder().decode(Expected.self, from: Data(contentsOf: fixture().appendingPathComponent("expected.json")))
    }

    fileprivate func makeStore() throws -> AppStore {
        let schema = Schema([
            PetEntity.self, HealthRecordEntity.self, HealthRecordAttachmentEntity.self, ReminderRuleEntity.self
        ])
        let container = try ModelContainer(for: schema, configurations: [
            ModelConfiguration(schema: schema, url: storeURL, cloudKitDatabase: .none)
        ])
        return AppStore(
            selectedPetID: nil, pets: [], reminders: [], records: [], hospitals: [],
            petRepository: SwiftDataPetRepository(modelContainer: container),
            healthRecordRepository: SwiftDataHealthRecordRepository(modelContainer: container),
            reminderRepository: SwiftDataReminderRepository(modelContainer: container),
            completionHistory: ReminderCompletionHistory(directory: folder)
        )
    }

    private func sorted<Item: Identifiable>(_ items: [Item]) -> [Item] where Item.ID == UUID {
        items.sorted { $0.id.uuidString < $1.id.uuidString }
    }
}

/// What 1.0.3 left behind for family sharing: changes it still had to send, and
/// the pet somebody shares with this device.
@MainActor
final class FamilyFilesFrom103Tests: XCTestCase {
    private var folder: URL!

    override func setUp() async throws {
        let fixture = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "store-1.0.3", withExtension: nil))
        folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.copyItem(at: fixture.appendingPathComponent("queue"), to: folder)
    }

    override func tearDown() async throws { try? FileManager.default.removeItem(at: folder) }

    func testEveryQueuedChangeIsSentOnceAndInOrder() async throws {
        let queue = FamilySharingLocalStore(directory: folder)
        let stored = try await queue.allPendingChanges()
        XCTAssertEqual(
            stored.map(\.kind), [.savePet, .saveHealthRecord, .saveReminder, .deleteHealthRecord, .completeReminder]
        )
        XCTAssertEqual(stored[1].healthRecord?.attachments.first?.data, Data(repeating: 5, count: 120_000))
        let sent = Sent()
        let result = await FamilySharingUploadCoordinator(store: queue) { change in
            await sent.add(change.id)
            return nil
        }.synchronize()
        let ids = await sent.ids
        XCTAssertEqual(ids, stored.map(\.id))
        XCTAssertEqual(result.remainingCount, 0)
        XCTAssertNil(result.errorDescription)
    }

    func testTheSharedPetAndItsTickAreShownAtOnce() async throws {
        let pets = FamilySharingLocalStore.cachedSharedPetsForLaunch(directory: folder)
        XCTAssertEqual(pets.map(\.pet.name), ["豆包"])
        let queue = FamilySharingLocalStore(directory: folder)
        let queued = try await queue.allPendingChanges()
        let shown = FamilySharingStore.applying(uploaded: [], queued: queued, to: pets)
        XCTAssertNotNil(shown[0].reminders[0].lastCompletedAt)
        XCTAssertEqual(shown[0].records.count, 2)
        // Nothing counts as unsent: 1.0.3 may have sent it without seeing the reply.
        let done = try XCTUnwrap(queued.last)
        let undo = FamilyPendingChange.undoCompletion(
            expecting: try XCTUnwrap(done.reminder), restoring: try XCTUnwrap(done.baseReminder),
            deleting: done.healthRecord, at: done.location
        )
        let isCancelled = try await queue.cancelUnsentCompletion(reversedBy: undo)
        XCTAssertFalse(isCancelled)
    }

    private actor Sent {
        private(set) var ids: [UUID] = []
        func add(_ id: UUID) { ids.append(id) }
    }
}

/// The same for a database written by 1.1.0, together with its other files: the
/// completions it can take back and the changes it still had to send.
@MainActor
final class UpgradeFrom110Tests: UpgradeFrom103Tests {
    override class var appVersion: String { "1.1.0" }
    override class var photoByte: UInt8 { 7 }

    override func setUp() async throws {
        try await super.setUp()
        let fixture = try fixture()
        for name in ["reminder-completions.json", "queue"] {
            try FileManager.default.copyItem(
                at: fixture.appendingPathComponent(name), to: folder.appendingPathComponent(name)
            )
        }
    }

    func testACompletionMadeWith110CanStillBeTakenBack() async throws {
        let store = try makeStore()
        await store.reloadPersistedData()
        let feeding = try XCTUnwrap(store.reminders.first { $0.kind == .feeding })
        let recordCount = store.records.count
        let loaded = await store.reminderUndoPlan(for: feeding.id)
        let plan = try XCTUnwrap(loaded)
        XCTAssertEqual(plan.dateSource, .known)
        let moved = try await store.changeReminderCompletion(
            plan, to: XCTUnwrap(feeding.lastCompletedAt).addingTimeInterval(-86_400)
        )
        XCTAssertEqual(store.records.count, recordCount)
        XCTAssertLessThan(moved.dueAt, feeding.dueAt)
        let changed = await store.reminderUndoPlan(for: feeding.id)
        let restored = try await store.undoReminderCompletion(XCTUnwrap(changed), deletingRecord: true)
        XCTAssertNil(restored.lastCompletedAt)
        XCTAssertEqual(store.records.count, recordCount - 1)
    }

    func testChangesQueuedBy110AreStillSent() async throws {
        let queue = FamilySharingLocalStore(directory: folder.appendingPathComponent("queue"))
        let changes = try await queue.allPendingChanges()
        XCTAssertEqual(changes.map(\.kind), [.saveHealthRecord, .completeReminder, .undoReminderCompletion])
        XCTAssertEqual(
            changes[0].healthRecord?.attachments.first { $0.kind == .image }?.data, Data(repeating: 7, count: 200_000)
        )
        XCTAssertNotNil(changes[1].healthRecord)
        XCTAssertEqual(changes[2].reminder?.id, changes[1].reminder?.id)
    }
}
