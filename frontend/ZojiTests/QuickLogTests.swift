import SwiftData
import SwiftUI
import XCTest
@testable import Zoji

@MainActor
final class QuickLogTests: XCTestCase {
    private let calendar = Calendar.current

    func testEveryKindTheFullFormOffersCanBeQuickLogged() {
        for kind in RecordKind.allCases { XCTAssertFalse(kind.suggestedTitle.isEmpty) }
        for species in PetSpecies.allCases {
            let offered = QuickLogKind.all(for: species).compactMap { kind -> RecordKind? in
                if case .record(let kind) = kind, kind != .life { kind } else { nil }
            }
            XCTAssertEqual(Set(offered), Set(RecordKind.healthCases(for: species)))
            XCTAssertEqual(offered.count, Set(offered).count)
            XCTAssertEqual(QuickLogKind.all(for: species).prefix(2), [.weight, .photo])
        }
    }

    func testFrequentKindsFallBackPerSpecies() {
        XCTAssertEqual(
            QuickLogKind.frequent(for: Pet(id: UUID(), name: "a", species: .cat), records: []),
            [.weight, .photo, .record(.externalDeworming)]
        )
        XCTAssertEqual(
            QuickLogKind.frequent(for: Pet(id: UUID(), name: "b", species: .bird), records: []),
            [.weight, .photo, .record(.cageCleaning)]
        )
    }

    func testFrequentKindsCountRecentHandWrittenRecordsOnly() {
        let now = Date()
        let pet = Pet(id: UUID(), name: "a", species: .cat)
        func record(_ kind: RecordKind, daysAgo: Int, notes: String? = nil) -> HealthRecord {
            HealthRecord(
                id: UUID(), petID: pet.id, kind: kind, title: "x",
                occurredAt: calendar.date(byAdding: .day, value: -daysAgo, to: now)!, notes: notes
            )
        }
        let records = [
            record(.medication, daysAgo: 1), record(.medication, daysAgo: 2),
            record(.bathGrooming, daysAgo: 3),
            record(.vaccine, daysAgo: 120), record(.vaccine, daysAgo: 121), record(.vaccine, daysAgo: 122),
            record(.medicalVisit, daysAgo: 1, notes: HealthRecord.reminderCompletionNoteMarker),
            record(.medicalVisit, daysAgo: 2, notes: HealthRecord.reminderCompletionNoteMarker),
            record(.medicalVisit, daysAgo: 3, notes: HealthRecord.reminderCompletionNoteMarker)
        ]
        XCTAssertEqual(
            QuickLogKind.frequent(for: pet, records: records, now: now),
            [.record(.medication), .record(.bathGrooming), .weight]
        )
    }

    func testChoosingAKindFillsItsNameButKeepsATypedOne() {
        let form = QuickLogForm(pet: local(.cat), kind: .record(.externalDeworming))
        XCTAssertEqual(form.title, RecordKind.externalDeworming.defaultTitle)
        XCTAssertTrue(form.canSave)
        form.select(.record(.vaccine))
        XCTAssertEqual(form.title, RecordKind.vaccine.defaultTitle)
        form.title = "猫三联"
        form.select(.record(.medicalVisit))
        XCTAssertEqual(form.title, "猫三联")
    }

    func testASuggestedNameNeverSticksToAnotherKind() {
        let form = QuickLogForm(pet: local(.cat), kind: .photo)
        form.select(.weight)
        form.select(.record(.vaccine))
        XCTAssertEqual(form.title, RecordKind.vaccine.defaultTitle)
        form.select(local(.bird))
        form.select(.record(.cageCleaning))
        XCTAssertEqual(form.title, RecordKind.cageCleaning.defaultTitle)
    }

    func testWhatIsFilledInIsAlwaysVisible() {
        let form = QuickLogForm(pet: local(.cat), kind: .record(.vaccine))
        form.add(.cost); form.costAmount = "85"
        form.select(local(.bird))
        form.select(.record(.cageCleaning))
        XCTAssertTrue(form.details.contains(.cost))
        form.remove(.cost)
        XCTAssertEqual(form.draft(for: .cageCleaning).costAmount, "")
        // Added again, it still has what was typed.
        form.add(.cost)
        XCTAssertEqual(form.draft(for: .cageCleaning).costAmount, "85")
        form.remove(.cost)
        XCTAssertTrue(form.addableDetails.contains(.cost))

        let moment = QuickLogForm(pet: local(.cat), kind: .photo)
        moment.attachments.attachments = [HealthRecordAttachment(data: Data([1]))]
        moment.select(.record(.medicalVisit))
        XCTAssertEqual(moment.details, [.attachments])
        moment.select(.weight)
        XCTAssertTrue(moment.leavesSomethingBehind)
    }

    func testDetailsWithoutAPlaceAreAskedAbout() {
        let form = QuickLogForm(pet: local(.cat, kilograms: 4), kind: .record(.medicalVisit))
        XCTAssertFalse(form.hasContent)
        form.costAmount = "85"
        XCTAssertTrue(form.hasContent)
        XCTAssertFalse(form.leavesSomethingBehind)
        form.select(.weight)
        XCTAssertTrue(form.leavesSomethingBehind)
        form.select(.photo)
        XCTAssertTrue(form.leavesSomethingBehind)
        form.remove(.cost)
        XCTAssertFalse(form.leavesSomethingBehind)
        form.providerName = "海边"
        XCTAssertEqual(form.draft(for: .life).providerName, "海边")
    }

    func testAPhotoMomentRefusesAPDF() async throws {
        let (store, pet) = try await makeStore(species: .cat)
        let form = QuickLogForm(pet: pet, kind: .photo)
        form.attachments.attachments = [HealthRecordAttachment(kind: .pdf, data: Data([1]))]
        let saved = await form.save(using: writer(store))
        XCTAssertFalse(saved)
        XCTAssertTrue(store.records.isEmpty)
    }

    func testARemovedReminderIsNotCreated() async throws {
        let (store, pet) = try await makeStore(species: .cat)
        let form = QuickLogForm(pet: pet, kind: .record(.vaccine))
        form.add(.reminder)
        form.remove(.reminder)
        let saved = await form.save(using: writer(store))
        XCTAssertTrue(saved)
        XCTAssertTrue(store.reminders.isEmpty)
    }

    func testSwitchingPetDropsAKindTheOtherSpeciesDoesNotHave() {
        let form = QuickLogForm(pet: local(.cat, kilograms: 4.6), kind: .record(.vaccine))
        form.select(local(.bird, kilograms: 0.036))
        XCTAssertNil(form.kind)
        XCTAssertFalse(form.canSave)
        XCTAssertEqual(form.weight, "36")
        form.select(.weight)
        form.select(local(.cat, kilograms: 4.6))
        XCTAssertEqual(form.kind, .weight)
        XCTAssertEqual(RegionalFormat.parseNumber(form.weight)!, RegionalFormat.displayedMass(fromKilograms: 4.6), accuracy: 0.01)
    }

    func testWeightStepsFollowTheUnit() {
        let bird = QuickLogForm(pet: local(.bird, kilograms: 0.036), kind: .weight)
        bird.stepWeight(up: true)
        XCTAssertEqual(bird.weight, "37")
        let cat = QuickLogForm(pet: local(.cat, kilograms: 4.6), kind: .weight)
        let before = RegionalFormat.parseNumber(cat.weight)!
        cat.stepWeight(up: false)
        XCTAssertEqual(RegionalFormat.parseNumber(cat.weight)!, before - 0.1, accuracy: 0.001)
        cat.weight = "0"
        cat.stepWeight(up: false)
        XCTAssertEqual(RegionalFormat.parseNumber(cat.weight), 0)
    }

    func testAMomentNeedsWordsOrAPhoto() {
        let form = QuickLogForm(pet: local(.dog), kind: .photo)
        XCTAssertFalse(form.canSave)
        form.notes = "  "
        XCTAssertFalse(form.canSave)
        form.notes = "公园撒欢"
        XCTAssertTrue(form.canSave)
        XCTAssertEqual(form.addableDetails, [.provider])
    }

    func testViewerCannotSave() {
        let form = QuickLogForm(pet: shared(role: .viewer), kind: .weight)
        form.weight = "4"
        XCTAssertFalse(form.canSave)
        let editor = QuickLogForm(pet: shared(role: .editor), kind: .weight)
        editor.weight = "4"
        XCTAssertTrue(editor.canSave)
    }

    func testSavingARecordWithEveryDetail() async throws {
        let (store, pet) = try await makeStore(species: .cat)
        let form = QuickLogForm(pet: pet, kind: .record(.externalDeworming))
        form.day = .yesterday
        form.add(.notes); form.notes = "背部滴剂"
        form.add(.cost); form.costAmount = "85"; form.currencyCode = "CNY"
        form.add(.provider); form.providerName = "安心宠物医院"
        form.add(.reminder); form.reminder.repeatOption = .every30Days
        let saved = await form.save(using: writer(store))
        XCTAssertTrue(saved, form.errorMessage ?? "")
        let record = try XCTUnwrap(store.records.first)
        XCTAssertEqual(record.kind, .externalDeworming)
        XCTAssertEqual(record.title, RecordKind.externalDeworming.defaultTitle)
        XCTAssertEqual(record.notes, "背部滴剂")
        XCTAssertEqual(record.costCents, 8_500)
        XCTAssertEqual(record.providerName, "安心宠物医院")
        XCTAssertTrue(calendar.isDateInYesterday(record.occurredAt))
        let reminder = try XCTUnwrap(store.reminders.first)
        XCTAssertEqual(reminder.sourceRecordID, record.id)
        XCTAssertEqual(reminder.intervalValue, 30)
    }

    func testAnInvalidReminderSavesNothing() async throws {
        let (store, pet) = try await makeStore(species: .cat)
        let form = QuickLogForm(pet: pet, kind: .record(.vaccine))
        form.add(.reminder)
        form.reminder.repeatOption = .customDays
        form.reminder.customIntervalDays = "0"
        let saved = await form.save(using: writer(store))
        XCTAssertFalse(saved)
        XCTAssertNotNil(form.errorMessage)
        XCTAssertTrue(store.records.isEmpty)
    }

    func testTryingAgainAfterAFailedReminderKeepsOneRecord() async throws {
        let reminders = FailingOnceReminderRepository()
        let (store, pet) = try await makeStore(species: .cat, reminderRepository: reminders)
        let form = QuickLogForm(pet: pet, kind: .record(.vaccine))
        form.add(.reminder)
        let first = await form.save(using: writer(store))
        XCTAssertFalse(first)
        let second = await form.save(using: writer(store))
        XCTAssertTrue(second, form.errorMessage ?? "")
        XCTAssertEqual(store.records.count, 1)
        XCTAssertEqual(store.reminders.count, 1)
    }

    func testSavingWeightAndAPhotoOnlyMoment() async throws {
        let (store, pet) = try await makeStore(species: .bird)
        let weight = QuickLogForm(pet: pet, kind: .weight)
        weight.weight = "36.5"
        let savedWeight = await weight.save(using: writer(store))
        XCTAssertTrue(savedWeight)
        XCTAssertEqual(try XCTUnwrap(store.pets.first?.weightKilograms), 0.0365, accuracy: 0.00001)

        let moment = QuickLogForm(pet: pet, kind: .photo)
        moment.attachments.attachments = [HealthRecordAttachment(data: Data([1, 2, 3]))]
        let savedMoment = await moment.save(using: writer(store))
        XCTAssertTrue(savedMoment, moment.errorMessage ?? "")
        XCTAssertEqual(store.records.first?.title, "生活记录")
        XCTAssertEqual(store.records.first?.kind, .life)
    }

    func testRecognizedTextOpensTheFieldsItFilled() {
        let form = QuickLogForm(pet: local(.cat), kind: .record(.medicalVisit))
        _ = form.apply(MedicalRecordRecognitionResult(
            text: "诊断：肠胃炎", suggestedTitle: "肠胃炎", suggestedProvider: "安心宠物医院", suggestedCost: 260
        ))
        XCTAssertEqual(form.title, "肠胃炎")
        XCTAssertEqual(form.details, [.notes, .cost, .provider])
        XCTAssertEqual(form.addableDetails, [.attachments, .reminder])
    }

    /// Text on every theme has to stay readable in light and dark.
    func testThemeContrast() {
        for theme in AppColorTheme.allCases {
            for style in [UIUserInterfaceStyle.light, .dark] {
                let traits = UITraitCollection(userInterfaceStyle: style)
                func color(_ color: Color) -> UIColor { UIColor(color).resolvedColor(with: traits) }
                let pairs: [(String, Color, Color)] = [
                    ("button", theme.onAccent, theme.accentFill),
                    ("accent on card", theme.accentText, theme.surface),
                    ("accent on page", theme.accentText, theme.background),
                    ("secondary on card", theme.secondaryText, theme.surface),
                    ("secondary on page", theme.secondaryText, theme.background),
                    ("warning on card", theme.warning, theme.surface)
                ]
                for (name, foreground, background) in pairs {
                    XCTAssertGreaterThanOrEqual(
                        color(foreground).contrast(with: color(background)), 4.5,
                        "\(theme.rawValue) \(style == .dark ? "dark" : "light"): \(name)"
                    )
                }
            }
        }
    }

    // MARK: Helpers

    private func local(_ species: PetSpecies, kilograms: Double? = nil) -> SelectedPet {
        .local(
            pet: Pet(
                id: UUID(), name: "a", species: species, weightKilograms: kilograms,
                weightEntries: kilograms.map { [WeightEntry(measuredAt: Date(), kilograms: $0)] }
            ),
            records: [], reminders: []
        )
    }

    private func shared(role: FamilyAccessRole) -> SelectedPet {
        let pet = Pet(id: UUID(), name: "s", species: .cat)
        return .shared(FamilySharedPet(
            location: FamilyShareLocation(zoneName: "z", zoneOwnerName: "o", databaseScope: .shared),
            ownerName: "o",
            role: role,
            payload: FamilyPetSharePayload(pet: pet, records: [], reminders: [])
        ))
    }

    private func writer(_ store: AppStore) -> RecordWriter {
        RecordWriter(store: store, familyStore: FamilySharingStore(restoredSharedPets: []))
    }

    private func makeStore(
        species: PetSpecies, reminderRepository: (any ReminderRepository)? = nil
    ) async throws -> (AppStore, SelectedPet) {
        let schema = Schema([
            PetEntity.self, HealthRecordEntity.self, HealthRecordAttachmentEntity.self, ReminderRuleEntity.self
        ])
        let container = try ModelContainer(for: schema, configurations: [
            ModelConfiguration(schema: schema, isStoredInMemoryOnly: true, cloudKitDatabase: .none)
        ])
        let store = AppStore.live(
            petRepository: SwiftDataPetRepository(modelContainer: container),
            healthRecordRepository: SwiftDataHealthRecordRepository(modelContainer: container),
            reminderRepository: reminderRepository ?? SwiftDataReminderRepository(modelContainer: container)
        )
        try await store.addPet(name: "a", species: species, breed: nil, sex: nil, birthday: nil, weightKilograms: nil)
        let pet = try XCTUnwrap(store.pets.first)
        return (store, .local(pet: pet, records: [], reminders: []))
    }
}

private actor FailingOnceReminderRepository: ReminderRepository {
    private var didFail = false
    private var items: [ReminderItem] = []

    func listReminders(petID: UUID) async throws -> [ReminderItem] { items.filter { $0.petID == petID } }
    func save(_ reminder: ReminderItem) async throws {
        guard didFail else { didFail = true; throw CocoaError(.fileWriteUnknown) }
        items.removeAll { $0.id == reminder.id }
        items.append(reminder)
    }
    func delete(reminderID: UUID) async throws { items.removeAll { $0.id == reminderID } }
    func deleteAll(petID: UUID) async throws { items.removeAll { $0.petID == petID } }
    func purgeLegacySoftDeletedEntities() async throws { }
}
