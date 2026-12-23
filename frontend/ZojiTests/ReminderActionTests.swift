import UserNotifications
import XCTest
@testable import Zoji

/// Buttons under a notification. Fictional data only.
@MainActor
final class ReminderActionTests: XCTestCase {
    private typealias Action = ReminderNotificationContent.Action
    private typealias Category = ReminderNotificationContent.Category
    private let calendar = Calendar.current
    private let pet = Pet(id: UUID(), name: "啾啾", species: .bird)
    private var directory: URL!
    private var defaults: UserDefaults!
    private var suite = ""

    override func setUp() async throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        suite = "test-\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suite)
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: directory)
        defaults.removePersistentDomain(forName: suite)
    }

    // MARK: Done

    func testDoneLogsTodayAndPlansTheNextOne() async {
        let env = makeEnvironment(at(0, 8))
        let response = await env.handler.handle(action: Action.done, userInfo: env.userInfo)
        XCTAssertEqual(response, .handled)
        XCTAssertEqual(env.store.records.count, 1)
        XCTAssertTrue(calendar.isDateInToday(env.store.records[0].occurredAt))
        XCTAssertEqual(env.store.reminders[0].dueAt, at(1, 8))
        XCTAssertEqual(env.failures.count, 0)
    }

    /// A second tap, a family member who was faster, or a changed date.
    func testAnOutdatedNotificationNeverRecordsTwice() async {
        let env = makeEnvironment(at(0, 8))
        _ = await env.handler.handle(action: Action.done, userInfo: env.userInfo)
        _ = await env.handler.handle(action: Action.done, userInfo: env.userInfo)
        XCTAssertEqual(env.store.records.count, 1)
        XCTAssertEqual(env.failures.count, 0)

        let moved = makeEnvironment(at(-1, 8))
        moved.store.reminders[0].dueAt = at(0, 8)
        _ = await moved.handler.handle(action: Action.done, userInfo: moved.userInfo)
        XCTAssertTrue(moved.store.records.isEmpty)
        XCTAssertEqual(moved.failures.count, 0)
    }

    /// Yesterday's widget tick is recorded first. Then "Done" counts for today
    /// only if the reminder really is due again today.
    func testATickBeforeTheButton() async {
        for (interval, records) in [(1, 2), (7, 1)] {
            let env = makeEnvironment(at(-1, 8), every: interval)
            let id = env.store.reminders[0].id
            var handler = env.handler
            handler.completeEarlierTicks = {
                _ = try? await env.store.completeReminder(id: id, at: self.at(-1, 9))
                return [id]
            }
            _ = await handler.handle(action: Action.done, userInfo: env.userInfo)
            XCTAssertEqual(env.store.records.count, records, "every \(interval) days")
            XCTAssertEqual(env.store.reminders[0].dueAt, interval == 1 ? at(1, 8) : at(6, 8))
            XCTAssertEqual(env.failures.count, 0)
        }
    }

    func testAFailureIsReported() async {
        let env = makeEnvironment(at(0, 8), records: BrokenRecordRepository())
        _ = await env.handler.handle(action: Action.done, userInfo: env.userInfo)
        XCTAssertTrue(env.store.records.isEmpty)
        XCTAssertEqual(env.store.reminders[0].dueAt, at(0, 8))
        XCTAssertEqual(env.failures.count, 1)
    }

    func testACaregiverCanTickOffAndAViewerCannot() async {
        for role in [FamilyAccessRole.editor, .viewer] {
            let reminder = makeReminder(at(0, 8))
            let family = FamilySharingStore(
                restoredSharedPets: [], completionHistory: ReminderCompletionHistory(directory: directory),
                localStore: FamilySharingLocalStore(directory: directory.appendingPathComponent(role.rawValue))
            )
            family.sharedPets = [FamilySharedPet(
                location: FamilyShareLocation(zoneName: role.rawValue, zoneOwnerName: "o", databaseScope: .shared),
                ownerName: "o", role: role,
                payload: FamilyPetSharePayload(pet: pet, records: [], reminders: [reminder])
            )]
            let store = AppStore(selectedPetID: nil, pets: [], reminders: [], records: [], hospitals: [])
            let completion = RemoteReminderCompletion(store: store, familyStore: family)
            let outcome = await completion.complete(reminderID: reminder.id, dueAt: reminder.dueAt)
            XCTAssertEqual(outcome, role == .editor ? .completed : .notAllowed)
            XCTAssertEqual(family.sharedPets[0].records.count, role == .editor ? 1 : 0)
        }
    }

    func testTappingTheNotificationItselfOpensTheApp() async {
        let env = makeEnvironment(at(0, 8))
        let response = await env.handler.handle(
            action: UNNotificationDefaultActionIdentifier, userInfo: env.userInfo
        )
        XCTAssertEqual(response, .openApp)
        XCTAssertTrue(env.store.records.isEmpty)
    }

    /// The app was reading its data when the button was tapped.
    func testACompletionDuringALoadIsNotOverwritten() async throws {
        let reminder = makeReminder(at(0, 8))
        let reminders = SlowReminderRepository(reminder)
        let store = AppStore(
            selectedPetID: pet.id, pets: [pet], reminders: [reminder], records: [], hospitals: [],
            healthRecordRepository: SlowRecordRepository(), reminderRepository: reminders, completionHistory: ReminderCompletionHistory(directory: directory)
        )
        async let load: Void = store.loadPersistedRemindersIfNeeded()
        try await Task.sleep(for: .milliseconds(30))
        _ = try await store.completeReminder(id: reminder.id)
        await load
        XCTAssertNotNil(store.reminders[0].lastCompletedAt)
        XCTAssertEqual(store.reminders[0].dueAt, at(1, 8))
    }

    // MARK: Later

    func testSnoozeWaitsAnHourOrUntilMorning() {
        XCTAssertEqual(ReminderSnooze.alertDate(from: at(0, 8)), at(0, 9))
        XCTAssertEqual(ReminderSnooze.alertDate(from: at(0, 20).addingTimeInterval(59 * 60)), at(0, 21).addingTimeInterval(59 * 60))
        XCTAssertEqual(ReminderSnooze.alertDate(from: at(0, 21)), at(1, 9))
        XCTAssertEqual(ReminderSnooze.alertDate(from: at(0, 23)), at(1, 9))
        XCTAssertEqual(ReminderSnooze.alertDate(from: at(1, 0).addingTimeInterval(30 * 60)), at(1, 9))
        // The button that said "tomorrow morning" always means it.
        XCTAssertEqual(ReminderSnooze.alertDate(from: at(1, 8), untilMorning: true), at(1, 9))
        XCTAssertEqual(ReminderSnooze.alertDate(from: at(0, 20), untilMorning: true), at(1, 9))
    }

    func testSnoozeKeepsTheDueDateAndIsForgottenOnceDone() async {
        let env = makeEnvironment(at(0, 8))
        _ = await env.handler.handle(action: Action.snooze, userInfo: env.userInfo)
        XCTAssertEqual(env.store.reminders[0].dueAt, at(0, 8))
        XCTAssertTrue(env.store.records.isEmpty)
        let snoozes = ReminderSnoozeStore(defaults: defaults)
        _ = await env.handler.handle(action: Action.snooze, userInfo: env.userInfo)
        XCTAssertEqual(snoozes.all().count, 1)
        // It really is planned, an hour from now, and leaves the others alone.
        let later = env.scheduler.planned.filter(\.isSnooze)
        XCTAssertEqual(later.map(\.alertAt), snoozes.all().map(\.alertAt))
        XCTAssertGreaterThan(env.scheduler.planned.count, 1)

        _ = await env.handler.handle(action: Action.done, userInfo: env.userInfo)
        XCTAssertFalse(env.scheduler.planned.contains(where: \.isSnooze))
        // Forgotten once its time has passed.
        XCTAssertTrue(snoozes.upcoming(now: Date().addingTimeInterval(2 * 86_400)).isEmpty)
        XCTAssertTrue(snoozes.all().isEmpty)
    }

    // MARK: The shared list of notifications

    private func plan(
        _ own: [ReminderItem], family: [FamilyAlertSource] = [], snoozes: [ReminderSnooze] = []
    ) -> ReminderNotificationPlanner.Plan {
        ReminderNotificationPlanner.plan(
            for: own, petNames: [pet.id: pet.name], family: family, snoozes: snoozes, now: at(0, 7)
        )
    }

    private func familyReminder(_ dueAt: Date) -> ReminderItem {
        ReminderItem(
            id: UUID(), petID: UUID(), title: "换水", kind: .waterChange, dueAt: dueAt,
            scheduleType: .intervalDays, intervalValue: 1, advanceDays: [0]
        )
    }

    func testSnoozeTakesOneSlotAndSaysHowLateItIs() {
        let reminder = makeReminder(at(0, 8))
        let evening = ReminderSnooze(reminderID: reminder.id, dueAt: reminder.dueAt, alertAt: at(1, 9))
        let later = plan([reminder], snoozes: [evening]).notifications.filter(\.isSnooze)
        XCTAssertEqual(later.map(\.advanceDay), [-1])
        XCTAssertEqual(later.map(\.canComplete), [true])

        // One for a date the reminder no longer has does not ring.
        let outdated = ReminderSnooze(reminderID: reminder.id, dueAt: at(-1, 8), alertAt: at(0, 9))
        XCTAssertFalse(plan([reminder], snoozes: [outdated]).notifications.contains(where: \.isSnooze))

        let many = (0 ..< 20).map { _ in makeReminder(at(0, 12)) }
        let soon = ReminderSnooze(reminderID: many[0].id, dueAt: many[0].dueAt, alertAt: at(0, 9))
        let full = plan(many, snoozes: [soon])
        XCTAssertEqual(full.notifications.count, ReminderNotificationPlanner.maximumCount)
        XCTAssertEqual(full.notifications.first?.isSnooze, true)

        // Also when more alerts than there are slots come before it.
        let crowd = (0 ..< 70).map { _ in makeReminder(at(0, 12)) }
        let last = ReminderSnooze(reminderID: crowd[0].id, dueAt: crowd[0].dueAt, alertAt: at(1, 9))
        let crowded = plan(crowd, snoozes: [last])
        XCTAssertEqual(crowded.notifications.count, ReminderNotificationPlanner.maximumCount)
        XCTAssertEqual(crowded.notifications.last?.isSnooze, true)
    }

    func testWeeklyRepeatsDoNotCrowdOutFirstAlerts() {
        let daily = (0 ..< 6).map { _ in makeReminder(at(0, 8)) }
        let far = makeReminder(at(80, 8))
        let few = plan(daily + [far])
        XCTAssertTrue(few.notifications.contains { $0.reminderID == far.id && $0.advanceDay == 0 })
        XCTAssertFalse(few.leavesOutAlerts)

        // Something overdue keeps ringing although many things are due next year.
        let overdue = makeReminder(at(-2, 8))
        let nextYear = (0 ..< 15).map { makeReminder(at(300 + $0, 8)) }
        let repeats = plan([overdue] + nextYear).notifications.filter { $0.reminderID == overdue.id }
        XCTAssertEqual(repeats.count, 10)
    }

    func testFamilyRemindersShareTheSlots() {
        let own = (0 ..< 12).map { makeReminder(at(3 + $0, 8)) }
        let first = familyReminder(at(0, 8)), viewed = familyReminder(at(0, 9))
        let result = plan(own, family: [
            FamilyAlertSource(petName: "豆包", canComplete: true, reminders: [first, own[0]]),
            FamilyAlertSource(petName: "啾啾", canComplete: false, reminders: [viewed])
        ])
        XCTAssertEqual(result.notifications.count, ReminderNotificationPlanner.maximumCount)
        XCTAssertEqual(result.notifications.prefix(2).map(\.reminderID), [first.id, viewed.id])
        XCTAssertEqual(result.notifications.prefix(2).map(\.petName), ["豆包", "啾啾"])
        XCTAssertEqual(result.notifications.prefix(2).map(\.canComplete), [true, false])
        // A reminder known both ways rings once.
        XCTAssertEqual(result.notifications.filter { $0.reminderID == own[0].id && $0.advanceDay == 0 }.count, 1)
    }

    func testFamilyRemindersArePlannedWithTheOwnOnes() async {
        let env = makeEnvironment(at(1, 8))
        let shared = familyReminder(at(1, 9))
        var sources = [FamilyAlertSource(petName: "豆包", canComplete: true, reminders: [shared])]
        env.store.familyAlerts = { sources }
        await env.store.rescheduleNotificationsForCurrentLanguage()
        XCTAssertEqual(Set(env.scheduler.planned.map(\.reminderID)), [shared.id, env.store.reminders[0].id])
        sources = []
        await env.store.rescheduleNotificationsForCurrentLanguage()
        XCTAssertEqual(Set(env.scheduler.planned.map(\.reminderID)), [env.store.reminders[0].id])
    }

    // MARK: Words and buttons

    func testOnlyDueNotificationsCanBeTickedOff() {
        func category(_ advanceDay: Int, hour: Int = 9, canComplete: Bool = true) -> String {
            ReminderNotificationContent.make(
                reminder: makeReminder(at(0, hour)), petName: "啾啾", advanceDay: advanceDay,
                alertAt: at(-advanceDay, hour), canComplete: canComplete
            ).categoryIdentifier
        }
        XCTAssertEqual(category(0), Category.due)
        XCTAssertEqual(category(-3), Category.due)
        XCTAssertEqual(category(0, hour: 21), Category.dueEvening)
        XCTAssertEqual(category(1), Category.notice)
        XCTAssertEqual(category(0, canComplete: false), "")
        for category in ReminderNotificationContent.categories where category.identifier == Category.notice {
            XCTAssertFalse(category.actions.contains { $0.identifier == Action.done })
        }
        for action in ReminderNotificationContent.categories.flatMap(\.actions) {
            XCTAssertFalse(action.options.contains(.foreground))
            XCTAssertFalse(action.options.contains(.authenticationRequired))
        }
    }

    func testTheNotificationNamesThePetAndNothingElse() {
        let content = ReminderNotificationContent.make(
            reminder: makeReminder(at(0, 8)), petName: "啾啾", advanceDay: 0, alertAt: at(0, 8), canComplete: true
        )
        XCTAssertTrue(content.title.contains("啾啾"))
        XCTAssertFalse(content.body.isEmpty)
        XCTAssertFalse((content.title + content.body).contains("%"))
    }

    // MARK: Helpers

    @MainActor private final class Failures { var count = 0 }

    private struct Environment {
        let store: AppStore
        let handler: ReminderActionHandler
        let userInfo: [AnyHashable: Any]
        let failures: Failures
        let scheduler: PlanningScheduler
    }

    private func makeEnvironment(
        _ dueAt: Date, every days: Int = 1, records: (any HealthRecordRepository)? = nil
    ) -> Environment {
        let reminder = makeReminder(dueAt, every: days)
        let scheduler = PlanningScheduler()
        let store = AppStore(
            selectedPetID: pet.id, pets: [pet], reminders: [reminder], records: [], hospitals: [],
            healthRecordRepository: records,
            notificationScheduler: scheduler,
            completionHistory: ReminderCompletionHistory(directory: directory)
        )
        store.snoozes = ReminderSnoozeStore(defaults: defaults)
        let failures = Failures()
        return Environment(
            store: store,
            handler: ReminderActionHandler(
                completion: RemoteReminderCompletion(
                    store: store, familyStore: FamilySharingStore(restoredSharedPets: [])
                ),
                snoozes: ReminderSnoozeStore(defaults: defaults),
                notifyFailure: { _ in failures.count += 1 }
            ),
            userInfo: ReminderNotificationContent.make(
                reminder: reminder, petName: pet.name, advanceDay: 0, alertAt: dueAt, canComplete: true
            ).userInfo,
            failures: failures,
            scheduler: scheduler
        )
    }

    private func makeReminder(_ dueAt: Date, every days: Int = 1) -> ReminderItem {
        ReminderItem(
            id: UUID(), petID: pet.id, title: "喂食", kind: .feeding, dueAt: dueAt,
            scheduleType: .intervalDays, intervalValue: days, advanceDays: [0]
        )
    }

    private func at(_ day: Int, _ hour: Int) -> Date {
        let start = calendar.date(byAdding: .day, value: day, to: calendar.startOfDay(for: Date()))!
        return calendar.date(bySettingHour: hour, minute: 0, second: 0, of: start)!
    }
}

private final class PlanningScheduler: ReminderNotificationScheduling, @unchecked Sendable {
    private(set) var planned: [PlannedReminderNotification] = []

    func requestAuthorization() async -> Bool { true }
    func replaceAllNotifications(with notifications: [PlannedReminderNotification]) async throws {
        planned = notifications
    }
}

private struct BrokenRecordRepository: HealthRecordRepository {
    func listRecords(petID: UUID, includingAttachmentData: Bool) async throws -> [HealthRecord] { [] }
    func record(id: UUID) async throws -> HealthRecord? { nil }
    func save(_ record: HealthRecord) async throws { throw CocoaError(.fileWriteUnknown) }
    func delete(recordID: UUID) async throws { }
    func deleteAll(petID: UUID) async throws { }
    func purgeLegacySoftDeletedEntities() async throws { }
    func updateDates(petID: UUID) async throws -> [UUID: Date] { [:] }
    func duplicateCounts() async throws -> DuplicateCounts { DuplicateCounts() }
}

private actor SlowReminderRepository: ReminderRepository {
    private var item: ReminderItem

    init(_ item: ReminderItem) { self.item = item }

    func listReminders(petID: UUID) async throws -> [ReminderItem] {
        let read = item
        try await Task.sleep(for: .milliseconds(120))
        return [read]
    }
    func save(_ reminder: ReminderItem) async throws { item = reminder }
    func delete(reminderID: UUID) async throws { }
    func deleteAll(petID: UUID) async throws { }
    func purgeLegacySoftDeletedEntities() async throws { }
    func updateDates(petID: UUID) async throws -> [UUID: Date] { [:] }
    func duplicateCounts() async throws -> DuplicateCounts { DuplicateCounts() }
}

private struct SlowRecordRepository: HealthRecordRepository {
    func listRecords(petID: UUID, includingAttachmentData: Bool) async throws -> [HealthRecord] { [] }
    func record(id: UUID) async throws -> HealthRecord? { nil }
    func save(_ record: HealthRecord) async throws { try await Task.sleep(for: .milliseconds(300)) }
    func delete(recordID: UUID) async throws { }
    func deleteAll(petID: UUID) async throws { }
    func purgeLegacySoftDeletedEntities() async throws { }
    func updateDates(petID: UUID) async throws -> [UUID: Date] { [:] }
    func duplicateCounts() async throws -> DuplicateCounts { DuplicateCounts() }
}
