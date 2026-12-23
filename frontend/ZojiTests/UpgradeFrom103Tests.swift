import SwiftData
import XCTest
@testable import Zoji

/// Opens a database written by version 1.0.3's own code, filled with made-up
/// pets, and checks that nothing is lost on the way to this version.
@MainActor
final class UpgradeFrom103Tests: XCTestCase {
    private struct Expected: Decodable {
        let pets: [Pet]
        let records: [HealthRecord]
        let reminders: [ReminderItem]
    }

    private var folder: URL!

    override func setUp() async throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let fixture = try fixture()
        try FileManager.default.copyItem(at: fixture.appendingPathComponent("Zoji-1.0.3.store"), to: storeURL)
        try FileManager.default.copyItem(
            at: fixture.appendingPathComponent("support"), to: folder.appendingPathComponent(".Zoji-1.0.3_SUPPORT")
        )
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: folder)
    }

    func testEverythingFrom103IsStillThere() async throws {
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
        XCTAssertEqual(attachments.first { $0.kind == .image }?.data, Data(repeating: 2, count: 200_000))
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
        XCTAssertEqual(TodayItem.all(for: active).count, store.reminders.filter(\.isEnabled).count)
    }

    // MARK: Helpers

    private var storeURL: URL { folder.appendingPathComponent("Zoji-1.0.3.store") }

    private func fixture() throws -> URL {
        try XCTUnwrap(Bundle(for: Self.self).url(forResource: "store-1.0.3", withExtension: nil))
    }

    private func expected() throws -> Expected {
        try JSONDecoder().decode(Expected.self, from: Data(contentsOf: fixture().appendingPathComponent("expected.json")))
    }

    private func makeStore() throws -> AppStore {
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
