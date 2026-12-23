import XCTest
@testable import Zoji

/// The widget's list and the work it leaves for the app. Fictional data only.
@MainActor
final class TodayWidgetTests: XCTestCase {
    private let calendar = Calendar.current
    private let bird = Pet(id: UUID(), name: "啾啾", species: .bird)
    private var folder: URL!
    private var files: TodayChecklistStore { TodayChecklistStore(folder: folder) }

    override func setUp() async throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    }

    override func tearDown() async throws { try? FileManager.default.removeItem(at: folder) }

    // MARK: The list

    func testTheListHoldsNoPrivateDetails() throws {
        let visit = reminder(.medicalVisit, "肾衰复查 张医生", due: at(0))
        let pills = reminder(.medication, "每天两片某某药", due: at(0))
        let list = TodayWidgetSync.checklist(for: [pet([visit, pills])], theme: "mint", now: at(0, 12))
        XCTAssertEqual(Set(list.items.map(\.title)), [RecordKind.medicalVisit.displayName, RecordKind.medication.displayName])
        let written = try XCTUnwrap(String(data: JSONEncoder().encode(list), encoding: .utf8))
        XCTAssertFalse(written.contains("肾衰"))
        XCTAssertFalse(written.contains("某某药"))
    }

    func testViewersGetACircleTheyCannotTick() throws {
        let item = reminder(.feeding, "喂食", due: at(0))
        let shared = SelectedPet.shared(FamilySharedPet(
            location: FamilyShareLocation(zoneName: "z", zoneOwnerName: "o", databaseScope: .shared),
            ownerName: "o", role: .viewer,
            payload: FamilyPetSharePayload(pet: bird, records: [], reminders: [item])
        ))
        let list = TodayWidgetSync.checklist(for: [shared], theme: "mint", now: at(0, 12))
        XCTAssertEqual(list.items.map(\.canComplete), [false])
        try files.save(list)
        try files.toggle(item.id)
        XCTAssertTrue(files.pending().isEmpty)
    }

    func testTheListTurnsOverAtMidnightAndSaysWhenItIsOld() {
        let today = reminder(.feeding, "喂食", due: at(0, 8)), tomorrow = reminder(.cageCleaning, "清洁", due: at(1, 8))
        let later = reminder(.birdBath, "洗浴", due: at(2, 8))
        let list = TodayWidgetSync.checklist(for: [pet([today, tomorrow, later])], theme: "mint", now: at(0, 12))
        XCTAssertEqual(list.items.map(\.reminderID), [today.id, tomorrow.id])

        let states = TodayChecklistState.timeline(checklist: list, pending: [], now: at(0, 12))
        XCTAssertEqual(states.map(\.date), [at(0, 12), at(1, 0), at(1, 12)])
        XCTAssertEqual(ids(states[0]), [today.id])
        XCTAssertEqual(ids(states[1]), [today.id, tomorrow.id])
        XCTAssertEqual(states[2].content, .outdated)
        XCTAssertEqual(TodayChecklistState.timeline(checklist: nil, pending: [], now: at(0)).map(\.content), [.outdated])
        let empty = TodayWidgetSync.checklist(for: [], theme: "mint", now: at(0, 12))
        XCTAssertEqual(TodayChecklistState.timeline(checklist: empty, pending: [], now: at(0, 12))[0].content, .empty)
    }

    func testTickingShowsAtOnceAndCanBeTakenBack() throws {
        let item = reminder(.feeding, "喂食", due: at(0))
        let list = TodayWidgetSync.checklist(for: [pet([item])], theme: "mint", now: at(0, 12))
        try files.save(list)
        try files.toggle(item.id, now: at(0, 12))
        XCTAssertEqual(list.items(on: at(0, 12), pending: files.pending()).map(\.isDone), [true])
        try files.toggle(item.id)
        XCTAssertTrue(files.pending().isEmpty)
    }

    // MARK: Catching up

    func testTheAppRecordsWhatWasTickedOnTheDayItWasTicked() async throws {
        let item = reminder(.feeding, "喂食", due: at(-1, 8))
        let store = makeStore([item])
        try files.save(TodayWidgetSync.checklist(for: [pet([item])], theme: "mint", now: at(-1, 9)))
        try files.toggle(item.id, now: at(-1, 9))
        await sync(store).completePendingChecks()
        XCTAssertEqual(store.records.map(\.occurredAt), [at(-1, 9)])
        XCTAssertEqual(store.reminders[0].dueAt, at(0, 8))
        XCTAssertTrue(files.pending().isEmpty)

        await sync(store).completePendingChecks()
        XCTAssertEqual(store.records.count, 1)
    }

    func testSomethingAlreadyDoneElsewhereIsNotRecordedAgain() async throws {
        let item = reminder(.feeding, "喂食", due: at(-1, 8))
        let store = makeStore([item])
        try files.save(TodayWidgetSync.checklist(for: [pet([item])], theme: "mint", now: at(-1, 9)))
        try files.toggle(item.id, now: at(-1, 9))
        _ = try await store.completeReminder(id: item.id)
        await sync(store).completePendingChecks()
        XCTAssertEqual(store.records.count, 1)
        XCTAssertTrue(files.pending().isEmpty)
    }

    // MARK: Helpers

    private func ids(_ state: TodayChecklistState) -> [UUID] {
        if case .items(let items) = state.content { items.map(\.reminderID) } else { [] }
    }

    private func sync(_ store: AppStore) -> TodayWidgetSync {
        TodayWidgetSync(
            store: store, familyStore: FamilySharingStore(restoredSharedPets: []), files: files, reloadWidgets: { }
        )
    }

    private func makeStore(_ reminders: [ReminderItem]) -> AppStore {
        AppStore(
            selectedPetID: bird.id, pets: [bird], reminders: reminders, records: [], hospitals: [],
            completionHistory: ReminderCompletionHistory(directory: folder)
        )
    }

    private func pet(_ reminders: [ReminderItem]) -> SelectedPet { .local(pet: bird, records: [], reminders: reminders) }

    private func reminder(_ kind: RecordKind, _ title: String, due: Date) -> ReminderItem {
        ReminderItem(
            id: UUID(), petID: bird.id, title: title, kind: kind, dueAt: due, scheduleType: .intervalDays, intervalValue: 1
        )
    }

    private func at(_ day: Int, _ hour: Int = 8) -> Date {
        let start = calendar.date(byAdding: .day, value: day, to: calendar.startOfDay(for: Date()))!
        return calendar.date(bySettingHour: hour, minute: 0, second: 0, of: start)!
    }
}
