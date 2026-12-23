import XCTest
@testable import Zoji

/// Fictional pets, records and reminders only.
@MainActor
final class TodayTests: XCTestCase {
    private let calendar = Calendar.current
    private let cat = Pet(id: UUID(), name: "团子", species: .cat)
    private let bird = Pet(id: UUID(), name: "啾啾", species: .bird)
    private lazy var now = at(0, hour: 12)

    // MARK: The list

    func testTodayHoldsOverdueAndDueItemsOfEveryPet() {
        let overdue = reminder(cat, due: at(-2)), dueLater = reminder(bird, due: at(0, hour: 23))
        let tomorrow = reminder(cat, due: at(1)), nextWeek = reminder(cat, due: at(7)), later = reminder(bird, due: at(8))
        let disabled = reminder(cat, due: at(0), isEnabled: false)
        let all = TodayItem.all(for: [
            pet(cat, [nextWeek, overdue, tomorrow, disabled]), pet(bird, [later, dueLater])
        ], now: now)
        let today = TodayItem.today(all, now: now)
        XCTAssertEqual(today.map(\.reminder.id), [overdue.id, dueLater.id])
        XCTAssertEqual(today.map { $0.isOverdue(now: now) }, [true, false])
        XCTAssertEqual(TodayItem.countInNextWeek(all, now: now), 2)
        XCTAssertTrue(all.first { $0.reminder.id == tomorrow.id }!.isEarly(now: now))
    }

    func testCompletedItemsStayInPlaceForTheRestOfTheDay() {
        let first = reminder(cat, due: at(-2)), second = reminder(bird, due: at(0, hour: 8), every: 1)
        let outcome = ReminderCompletionRule.complete(first, at: now)
        let snapshot = ReminderCompletionSnapshot(before: first, completed: outcome.reminder, record: outcome.record, tappedAt: now)
        let pets = [pet(cat, [outcome.reminder]), pet(bird, [second])]
        let today = TodayItem.today(TodayItem.all(for: pets, snapshots: [first.id: snapshot], now: now), now: now)
        XCTAssertEqual(today.map(\.reminder.id), [first.id, second.id])
        XCTAssertEqual(today[0].state, .done(now))

        let nextDay = at(1, hour: 9)
        let tomorrow = TodayItem.today(TodayItem.all(for: pets, snapshots: [first.id: snapshot], now: nextDay), now: nextDay)
        XCTAssertEqual(tomorrow.map(\.reminder.id), [second.id])
    }

    func testCompletionsMadeByFamilyAreShownWithoutASnapshot() {
        let done = ReminderCompletionRule.complete(reminder(cat, due: at(-1)), at: now).reminder
        let today = TodayItem.today(TodayItem.all(for: [pet(cat, [done])], now: now), now: now)
        XCTAssertEqual(today.map(\.isDone), [true])
    }

    func testACompletedOneOffStaysVisibleToday() {
        let done = ReminderCompletionRule.complete(reminder(cat, due: at(0), every: nil), at: now).reminder
        XCTAssertFalse(done.isEnabled)
        XCTAssertEqual(TodayItem.today(TodayItem.all(for: [pet(cat, [done])], now: now), now: now).count, 1)
    }

    /// Logged for yesterday: a monthly item stays ticked, a daily one is due again.
    func testMovingACompletionToYesterday() {
        let monthly = reminder(cat, due: at(0), every: 30), daily = reminder(bird, due: at(-1, hour: 8), every: 1)
        let items = [monthly, daily].map { before -> (ReminderItem, ReminderCompletionSnapshot) in
            let outcome = ReminderCompletionRule.complete(before, at: at(-1, hour: 12))
            return (outcome.reminder, ReminderCompletionSnapshot(
                before: before, completed: outcome.reminder, record: outcome.record, tappedAt: now
            ))
        }
        let all = TodayItem.all(
            for: [pet(cat, [items[0].0]), pet(bird, [items[1].0])],
            snapshots: Dictionary(uniqueKeysWithValues: items.map { ($0.0.id, $0.1) }), now: now
        )
        let today = Dictionary(uniqueKeysWithValues: TodayItem.today(all, now: now).map { ($0.reminder.id, $0) })
        XCTAssertEqual(today[monthly.id]?.isDone, true)
        XCTAssertEqual(today[daily.id]?.isDone, false)
        XCTAssertEqual(today[daily.id]?.isOverdue(now: now), false)
    }

    func testDailyCareMissedAtMidnightIsOneOverdueLine() {
        let daily = reminder(bird, due: at(-3, hour: 8), every: 1)
        let today = TodayItem.today(TodayItem.all(for: [pet(bird, [daily])], now: now), now: now)
        XCTAssertEqual(today.count, 1)
        XCTAssertTrue(today[0].isOverdue(now: now))
        XCTAssertTrue(today[0].status(now: now).contains("3"))
    }

    func testViewerRowsSaySo() {
        let shared = SelectedPet.shared(FamilySharedPet(
            location: FamilyShareLocation(zoneName: "z", zoneOwnerName: "o", databaseScope: .shared),
            ownerName: "o", role: .viewer,
            payload: FamilyPetSharePayload(pet: cat, records: [], reminders: [reminder(cat, due: at(0))])
        ))
        let item = TodayItem.all(for: [shared], now: now)[0]
        XCTAssertTrue(item.spokenLabel(now: now).contains(L10n.string("仅查看")))
    }

    func testRowsSayWhenAndHowOften() {
        let morning = reminder(bird, due: at(0, hour: 8), every: 1), evening = reminder(bird, due: at(0, hour: 18), every: 1)
        let items = TodayItem.all(for: [pet(bird, [morning, evening])], now: now)
        XCTAssertNotEqual(items[0].status(now: now), items[1].status(now: now))
        XCTAssertTrue(items[0].spokenLabel(now: now).contains(L10n.string("每天")))
        // The time is said once.
        XCTAssertNil(TodayItem.all(for: [pet(bird, [reminder(bird, due: at(0), every: 1)])], now: now)[0].repeats(now: now))
        let weekly = TodayItem.all(for: [pet(cat, [reminder(cat, due: at(3), every: 7)])], now: now)[0]
        XCTAssertEqual(weekly.repeats(now: now), ReminderRepeatOption.weekly.displayName)
    }

    /// The page must be right at once, before anything is written to disk.
    func testATickedRowIsKnownWithoutTheHistoryOnDisk() async throws {
        let overdue = reminder(cat, due: at(-2))
        let store = makeStore(overdue)
        _ = try await store.completeReminder(id: overdue.id)
        XCTAssertEqual(store.recentCompletions[overdue.id]?.before, overdue)
        let loaded = await store.reminderUndoPlan(for: overdue.id)
        try await store.changeReminderCompletion(XCTUnwrap(loaded), to: ReminderCompletionRule.completionTime(on: at(-1)))
        let item = TodayItem.all(for: [pet(cat, store.reminders)], snapshots: store.recentCompletions)[0]
        XCTAssertTrue(item.isDone)
        XCTAssertEqual(item.dueAt, overdue.dueAt)
    }

    func testAnUnfinishedLogSurvivesANotification() {
        let navigation = AppNavigation()
        let form = QuickLogForm(pet: pet(cat, []), kind: .record(.vaccine))
        navigation.quickLog = form
        form.notes = "写到一半"
        navigation.open(ReminderNotificationRoute(reminderID: UUID(), petID: UUID()))
        XCTAssertNotNil(navigation.quickLog)
        form.notes = ""
        navigation.open(ReminderNotificationRoute(reminderID: UUID(), petID: UUID()))
        XCTAssertNil(navigation.quickLog)
    }

    func testArchivingTheLastOwnPetStillShowsSharedOnes() {
        let shared = FamilySharedPet(
            location: FamilyShareLocation(zoneName: "z", zoneOwnerName: "o", databaseScope: .shared),
            ownerName: "o", role: .editor, payload: FamilyPetSharePayload(pet: bird, records: [], reminders: [])
        )
        let family = FamilySharingStore(restoredSharedPets: [shared])
        family.selectPrivatePet()
        let store = AppStore(selectedPetID: nil, pets: [], reminders: [], records: [], hospitals: [])
        XCTAssertEqual(store.selectedPet(using: family)?.pet.id, bird.id)
    }

    func testSomethingLoggedJustNowCountsAsToday() {
        let old = record(cat, .externalDeworming, -30)
        var fresh = record(cat, .externalDeworming, 0)
        fresh.occurredAt = now.addingTimeInterval(120)
        let facts = LastTimeFact.facts(for: .local(pet: cat, records: [old, fresh], reminders: []), now: now)
        XCTAssertEqual(facts[0].lastAt, fresh.occurredAt)
    }

    // MARK: Facts and timeline

    func testLastTimeFactsUseTheNewestRecordPerKind() {
        let records = [
            record(cat, .bathGrooming, -9), record(cat, .bathGrooming, -40), record(cat, .life, -1),
            record(cat, .externalDeworming, -30), record(cat, .medicalVisit, -41), record(cat, .vaccine, -285)
        ]
        let next = reminder(cat, due: at(20), kind: .externalDeworming)
        let facts = LastTimeFact.facts(for: .local(pet: cat, records: records, reminders: [next]), now: now)
        XCTAssertEqual(facts.map(\.kind), [.bathGrooming, .externalDeworming, .medicalVisit])
        XCTAssertEqual(facts[1].nextAt, next.dueAt)
        XCTAssertNil(facts[0].nextAt)
        XCTAssertTrue(facts[0].detail(now: now).contains("9"))
    }

    func testDailyCareIsFoldedPerDayAndNothingIsLost() {
        let marker = HealthRecord.reminderCompletionNoteMarker
        let folded = [record(bird, .feeding, -1, notes: marker), record(bird, .waterChange, -1, notes: marker)]
        let alone = record(bird, .feeding, -2, notes: marker)
        let written = record(bird, .feeding, -1, notes: "吃得少")
        let visit = record(bird, .medicalVisit, -1, notes: marker)
        let records = folded + [alone, written, visit]
        let entries = TimelineEntry.entries(for: records)
        XCTAssertEqual(entries.count, 4)
        let everything = entries.flatMap { entry -> [UUID] in
            switch entry {
            case .record(let record): [record.id]
            case .dailyCare(_, let records): records.map(\.id)
            }
        }
        XCTAssertEqual(Set(everything), Set(records.map(\.id)))
        XCTAssertEqual(everything.count, records.count)
        XCTAssertEqual(TimelineMonth.months(for: entries).flatMap(\.entries).count, 4)
    }

    func testWeightChangeCoversTheWholeHistory() {
        func entry(_ kilograms: Double, _ day: Int) -> WeightEntry { WeightEntry(measuredAt: at(day), kilograms: kilograms) }
        XCTAssertNil(WeightChange(entries: [entry(4, -1)], species: .cat))
        XCTAssertNil(WeightChange(entries: [entry(4, -2), entry(4, -1)], species: .cat))
        XCTAssertEqual(WeightChange(entries: [entry(0.034, -9), entry(0.036, -1)], species: .bird)?.text, "+2 g")
        XCTAssertEqual(WeightChange(entries: [entry(0.036, -9), entry(0.034, -1)], species: .bird)?.text, "−2 g")
    }

    // MARK: Changing the day

    func testChangingTheDayMovesTheRecordAndTheNextDate() async throws {
        let env = makeStore(reminder(cat, due: at(0), every: 30))
        let id = env.reminders[0].id
        _ = try await env.completeReminder(id: id)
        let recordID = env.records[0].id
        let loaded = await env.reminderUndoPlan(for: id)
        let plan = try XCTUnwrap(loaded)
        let yesterday = ReminderCompletionRule.completionTime(on: at(-1))
        let changed = try await env.changeReminderCompletion(plan, to: yesterday)
        XCTAssertEqual(env.records.map(\.id), [recordID])
        XCTAssertEqual(env.records[0].occurredAt, yesterday)
        XCTAssertEqual(changed.lastCompletedAt, yesterday)
        XCTAssertTrue(calendar.isDate(changed.dueAt, inSameDayAs: at(29)))

        // And it can still be taken back completely.
        let undo = await env.reminderUndoPlan(for: id)
        let restored = try await env.undoReminderCompletion(XCTUnwrap(undo), deletingRecord: true)
        XCTAssertEqual(restored.dueAt, at(0))
        XCTAssertNil(restored.lastCompletedAt)
        XCTAssertTrue(env.records.isEmpty)
    }

    func testTheDayCannotBeInTheFuture() async throws {
        let env = makeStore(reminder(cat, due: at(0), every: 30))
        let id = env.reminders[0].id
        _ = try await env.completeReminder(id: id)
        let before = env.reminders
        let plan = await env.reminderUndoPlan(for: id)
        do {
            try await env.changeReminderCompletion(XCTUnwrap(plan), to: Date().addingTimeInterval(3_600))
            XCTFail("A future day was accepted")
        } catch {}
        XCTAssertEqual(env.reminders, before)
    }

    func testAnOverdueReminderCanBeRenamedWithoutLosingItsDate() async throws {
        let overdue = reminder(cat, due: at(-3))
        let env = makeStore(overdue)
        try await env.updateReminder(
            id: overdue.id, petID: cat.id, title: "新名字", kind: overdue.kind, dueAt: overdue.dueAt,
            scheduleType: overdue.scheduleType, intervalValue: overdue.intervalValue, advanceDays: overdue.advanceDays
        )
        XCTAssertEqual(env.reminders[0].title, "新名字")
        XCTAssertEqual(env.reminders[0].dueAt, overdue.dueAt)
        do {
            try await env.updateReminder(
                id: overdue.id, petID: cat.id, title: "x", kind: overdue.kind, dueAt: at(-1),
                scheduleType: overdue.scheduleType, intervalValue: overdue.intervalValue, advanceDays: [0]
            )
            XCTFail("A different past date was accepted")
        } catch {}
    }

    // MARK: Navigation and the notice

    func testANotificationOpensAllRemindersOnToday() {
        let navigation = AppNavigation()
        navigation.tab = .hospitals
        navigation.showsSettings = true
        let route = ReminderNotificationRoute(reminderID: UUID(), petID: UUID())
        navigation.open(route)
        XCTAssertEqual(navigation.tab, .today)
        XCTAssertTrue(navigation.showsAllReminders)
        XCTAssertFalse(navigation.showsSettings)
        XCTAssertEqual(navigation.highlightedReminderID, route.reminderID)
    }

    func testMovedNoticeIsOnlyForPeopleWhoUpdated() throws {
        for (hadConsent, expected) in [(true, true), (false, false)] {
            let suite = "test-\(UUID().uuidString)"
            let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
            defer { defaults.removePersistentDomain(forName: suite) }
            if hadConsent { defaults.set(true, forKey: AppPrivacyConsent.storageKey) }
            MovedNotice.prepare(defaults: defaults)
            XCTAssertEqual(defaults.bool(forKey: MovedNotice.storageKey), expected)
            // Accepting the terms or closing the notice later must not bring it back.
            defaults.set(true, forKey: AppPrivacyConsent.storageKey)
            defaults.set(false, forKey: MovedNotice.storageKey)
            MovedNotice.prepare(defaults: defaults)
            XCTAssertFalse(defaults.bool(forKey: MovedNotice.storageKey))
        }
    }

    func testOnlyFoldablesMayTurn() {
        for size in [CGSize(width: 1206, height: 2622), CGSize(width: 1320, height: 2868), CGSize(width: 750, height: 1334)] {
            XCTAssertEqual(SupportedOrientations.mask(forDisplay: size), .portrait)
        }
        for size in [CGSize(width: 1878, height: 2670), CGSize(width: 2670, height: 1878), CGSize(width: 1398, height: 2034)] {
            XCTAssertEqual(SupportedOrientations.mask(forDisplay: size), .allButUpsideDown)
        }
    }

    func testWholeAmountsAreShort() {
        XCTAssertFalse(RegionalFormat.shortCurrencyString(minorUnits: 12_000, code: "CNY").contains("00"))
        XCTAssertTrue(RegionalFormat.shortCurrencyString(minorUnits: 12_050, code: "CNY").contains("120.5"))
    }

    // MARK: Helpers

    private func at(_ day: Int, hour: Int = 9) -> Date {
        let start = calendar.date(byAdding: .day, value: day, to: calendar.startOfDay(for: Date()))!
        return calendar.date(bySettingHour: hour, minute: 0, second: 0, of: start)!
    }

    private func reminder(
        _ pet: Pet, due: Date, every days: Int? = 30, kind: RecordKind = .custom, isEnabled: Bool = true
    ) -> ReminderItem {
        ReminderItem(
            id: UUID(), petID: pet.id, title: "x", kind: kind, dueAt: due,
            scheduleType: days == nil ? .oneOff : .intervalDays, intervalValue: days, isEnabled: isEnabled
        )
    }

    private func record(_ pet: Pet, _ kind: RecordKind, _ day: Int, notes: String? = nil) -> HealthRecord {
        HealthRecord(id: UUID(), petID: pet.id, kind: kind, title: kind.displayName, occurredAt: at(day), notes: notes)
    }

    private func pet(_ pet: Pet, _ reminders: [ReminderItem]) -> SelectedPet {
        .local(pet: pet, records: [], reminders: reminders)
    }

    private func makeStore(_ reminder: ReminderItem) -> AppStore {
        AppStore(
            selectedPetID: cat.id, pets: [cat], reminders: [reminder], records: [], hospitals: [],
            completionHistory: ReminderCompletionHistory(
                directory: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            )
        )
    }
}
