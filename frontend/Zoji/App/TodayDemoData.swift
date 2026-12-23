#if DEBUG
import Foundation
import SwiftData

/// The made-up household of the design drawings: a cat, a budgie and a dog
/// shared by family. Used with `-zojiMarketingDemo -zojiDemoToday`; add
/// `-zojiScene <name>` to open a certain page. In memory only.
extension MarketingDemoData {
    static var isTodayScene: Bool { ProcessInfo.processInfo.arguments.contains("-zojiDemoToday") }

    static var scene: String? {
        let arguments = ProcessInfo.processInfo.arguments
        guard let index = arguments.firstIndex(of: "-zojiScene"), arguments.indices.contains(index + 1) else { return nil }
        return arguments[index + 1]
    }

    private static func id(_ number: Int) -> UUID {
        UUID(uuidString: String(format: "7A000000-0000-4000-8000-%012d", number))!
    }

    private static func word(_ chinese: String, _ english: String) -> String { L10n.usesEnglish ? english : chinese }

    private static func day(_ offset: Int, hour: Int = 9) -> Date {
        let calendar = Calendar.current
        let day = calendar.date(byAdding: .day, value: offset, to: calendar.startOfDay(for: Date()))!
        return calendar.date(bySettingHour: hour, minute: 0, second: 0, of: day)!
    }

    private static func weights(_ values: [(Int, Double)], from number: Int) -> [WeightEntry] {
        values.enumerated().map { WeightEntry(id: id(number + $0), measuredAt: day($1.0), kilograms: $1.1) }
    }

    private static let catID = id(1), birdID = id(2), dogID = id(3)

    static func installTodayScene(in container: ModelContainer) {
        if let theme = argument(after: "-zojiTheme") { UserDefaults.standard.set(theme, forKey: AppColorTheme.storageKey) }
        if let appearance = argument(after: "-zojiAppearance") {
            UserDefaults.standard.set(appearance, forKey: AppAppearance.storageKey)
        }
        UserDefaults.standard.set(
            (L10n.usesEnglish ? AppUnitSystem.us : .metric).rawValue, forKey: AppUnitSystem.storageKey
        )

        let calendar = Calendar.current
        let cat = Pet(
            id: catID, name: word("年糕", "Mochi"), species: .cat, breed: "橘猫", avatarPresetID: "cat-orange-tabby",
            sex: .female, birthday: calendar.date(byAdding: .month, value: -40, to: Date()), weightKilograms: 4.6,
            weightEntries: weights(
                [(-340, 4.0), (-280, 4.1), (-220, 4.2), (-190, 4.2), (-130, 4.4), (-70, 4.5), (-12, 4.6)], from: 100
            )
        )
        let bird = Pet(
            id: birdID, name: word("啾啾", "Kiwi"), species: .bird, breed: "虎皮鹦鹉", avatarPresetID: "bird-budgie-green",
            sex: .male, birthday: calendar.date(byAdding: .month, value: -14, to: Date()), weightKilograms: 0.036,
            weightEntries: weights([(-90, 0.034), (-60, 0.035), (-30, 0.036), (-6, 0.036)], from: 120)
        )
        let clinic = word("安心宠物医院", "Anxin Animal Hospital")
        var records = [
            record(1, catID, .bathGrooming, -9, provider: word("毛球洗护", "Furball Grooming"), cost: 120),
            record(2, catID, .life, -14, title: word("第一次看雪", "First snow")),
            record(3, catID, .externalDeworming, -30),
            record(4, catID, .medicalVisit, -41, title: word("软便复查", "Follow-up visit"), provider: clinic, cost: 260),
            record(5, catID, .internalDeworming, -62),
            record(6, catID, .vaccine, -285, title: word("猫三联加强", "FVRCP Booster"), provider: clinic, cost: 180),
            record(7, birdID, .molting, -48, title: word("开始换羽", "Molt started"))
        ]
        for back in 1 ... 3 {
            records.append(record(10 + back * 2, birdID, .feeding, -back, isCompletion: true))
            records.append(record(11 + back * 2, birdID, .waterChange, -back, isCompletion: true))
        }
        records.append(record(30, birdID, .cageCleaning, -6, isCompletion: true))
        if scene == "vet" {
            records.append(record(50, catID, .custom, -120, title: word("洗牙", "Dental Cleaning"), provider: clinic))
            for week in 0 ..< 6 {
                records.append(record(51 + week, catID, .custom, -3 - week * 7, title: word("剪指甲", "Nail Trim"), isCompletion: true))
            }
        }
        let reminders = [
            reminder(1, birdID, .feeding, 0, every: 1, hour: 10), reminder(2, birdID, .waterChange, 0, every: 1, hour: 11),
            reminder(3, catID, .externalDeworming, 0, every: 30, hour: 20),
            reminder(4, birdID, .cageCleaning, 1, every: 7),
            reminder(5, catID, .vaccine, 80, every: 365, title: word("狂犬疫苗", "Rabies Vaccine"))
        ]

        let context = ModelContext(container)
        for (index, pet) in [cat, bird].enumerated() {
            let entity = PetEntity(id: pet.id, ownerID: PrivateDataScope.ownerID, name: pet.name, species: pet.species)
            entity.breed = pet.breed
            entity.avatarPresetID = pet.avatarPresetID
            entity.sexRawValue = pet.sex?.rawValue
            entity.birthday = pet.birthday
            entity.weightKilograms = pet.weightKilograms
            entity.weightHistoryData = try? JSONEncoder().encode(pet.weightEntries)
            entity.createdAt = day(-400 + index)
            context.insert(entity)
        }
        for record in records {
            let entity = HealthRecordEntity(
                id: record.id, petID: record.petID, kind: record.kind, title: record.title, occurredAt: record.occurredAt
            )
            entity.providerName = record.providerName
            entity.costCents = record.costCents
            entity.currencyCode = record.currencyCode
            entity.notes = record.notes
            context.insert(entity)
        }
        for reminder in reminders {
            let entity = ReminderRuleEntity(
                id: reminder.id, petID: reminder.petID, kind: reminder.kind,
                scheduleType: reminder.scheduleType, dueAt: reminder.dueAt
            )
            entity.title = reminder.title
            entity.intervalValue = reminder.intervalValue
            entity.advanceDays = reminder.advanceDays
            context.insert(entity)
        }
        try? context.save()
    }

    static func makeTodayFamilyStore() -> FamilySharingStore {
        let dog = Pet(
            id: dogID, name: word("豆包", "Biscuit"), species: .dog, breed: "柴犬", avatarPresetID: "dog-shiba-inu",
            sex: .male, birthday: Calendar.current.date(byAdding: .month, value: -38, to: Date()), weightKilograms: 9.4,
            weightEntries: weights([(-60, 9.2), (-20, 9.4)], from: 140)
        )
        let store = FamilySharingStore(restoredSharedPets: [FamilySharedPet(
            location: FamilyShareLocation(
                // Never seen before, so the note comes up every time.
                zoneName: scene == "family-notice" ? "demo-\(UUID().uuidString)" : "demo-dog", zoneOwnerName: "demo", databaseScope: .shared),
            ownerName: word("小雨", "Alex"),
            role: ProcessInfo.processInfo.arguments.contains("-zojiViewer") ? .viewer : .editor,
            payload: FamilyPetSharePayload(
                pet: dog,
                records: [record(40, dogID, .bathGrooming, -32, cost: 150), record(41, dogID, .internalDeworming, -87)],
                reminders: [
                    reminder(6, dogID, .bathGrooming, -2, every: 30), reminder(7, dogID, .internalDeworming, 3, every: 90)
                ]
            )
        )])
        store.selectPrivatePet()
        if scene != "family-notice" { FamilyNotices.shared.close(store.sharedPets) }
        return store
    }

    private static func argument(after name: String) -> String? {
        let arguments = ProcessInfo.processInfo.arguments
        guard let index = arguments.firstIndex(of: name), arguments.indices.contains(index + 1) else { return nil }
        return arguments[index + 1]
    }

    private static func record(
        _ number: Int, _ petID: UUID, _ kind: RecordKind, _ offset: Int, title: String? = nil,
        provider: String? = nil, cost: Int? = nil, isCompletion: Bool = false
    ) -> HealthRecord {
        HealthRecord(
            id: id(200 + number), petID: petID, kind: kind, title: title ?? kind.defaultTitle, occurredAt: day(offset),
            providerName: provider, costCents: cost.map { $0 * 100 }, currencyCode: cost == nil ? nil : L10n.usesEnglish ? "USD" : "CNY",
            notes: isCompletion ? HealthRecord.reminderCompletionNoteMarker : nil
        )
    }

    private static func reminder(
        _ number: Int, _ petID: UUID, _ kind: RecordKind, _ offset: Int, every days: Int, hour: Int = 9,
        title: String? = nil
    ) -> ReminderItem {
        ReminderItem(
            id: id(300 + number), petID: petID, title: title ?? kind.defaultTitle, kind: kind,
            dueAt: day(offset, hour: hour), scheduleType: .intervalDays, intervalValue: days, advanceDays: [0]
        )
    }

    // MARK: Pages

    /// Opens the page named by `-zojiScene` once the data is there.
    static func openScene(navigation: AppNavigation, store: AppStore, familyStore: FamilySharingStore) async {
        guard isTodayScene, let scene else { return }
        for _ in 0 ..< 50 where !store.hasLoadedEverything { try? await Task.sleep(for: .milliseconds(100)) }
        guard let pet = store.selectedPet(using: familyStore) else { return }
        func complete(_ number: Int) async {
            _ = try? await store.completeReminder(id: id(300 + number))
        }
        switch scene {
        case "log": navigation.quickLog = QuickLogForm(pet: pet, kind: .record(.externalDeworming))
        case "log-weight": navigation.quickLog = QuickLogForm(pet: pet, kind: .weight)
        case "log-photo": navigation.quickLog = QuickLogForm(pet: pet, kind: .photo)
        case "log-more":
            let form = QuickLogForm(pet: pet, kind: .record(.medicalVisit))
            QuickLogForm.Detail.allCases.forEach(form.add)
            navigation.quickLog = form
        // The page starts at its end, or its menu opens the recap.
        case "recap-card": break
        case "recap", "records": navigation.openRecords(.timeline)
        case "weight": navigation.openRecords(.weight)
        case "costs": navigation.openRecords(.costs)
        case "vet":
            navigation.openRecords(.timeline)
            navigation.showsVetSummary = true
        case "reminders": navigation.showsAllReminders = true
        case "settings": navigation.showsSettings = true
        case "hospitals": navigation.tab = .hospitals
        case "done", "banner", "when":
            await complete(1)
            await complete(2)
            if scene == "banner", let reminder = store.reminders.first(where: { $0.id == id(302) }) {
                ReminderBannerCenter.shared.show(.completed(
                    reminder.withDueDate(day(0)), nextDueAt: reminder.dueAt, sharedPetID: nil
                ))
            }
        case "early":
            await complete(4)
            if let reminder = store.reminders.first(where: { $0.id == id(304) }) {
                navigation.showsAllReminders = true
                ReminderBannerCenter.shared.show(.completed(
                    reminder.withDueDate(day(1)), nextDueAt: reminder.dueAt, sharedPetID: nil
                ))
            }
        case "moved-notice": UserDefaults.standard.set(true, forKey: MovedNotice.storageKey)
        case "bird":
            if let bird = store.selectablePets(using: familyStore).first(where: { $0.pet.id == birdID }) {
                store.select(bird, using: familyStore)
            }
            navigation.openRecords(.timeline)
        case "vet-bird":
            if let bird = store.selectablePets(using: familyStore).first(where: { $0.pet.id == birdID }) {
                store.select(bird, using: familyStore)
            }
            navigation.openRecords(.timeline)
            navigation.showsVetSummary = true
        default: break
        }
    }
}

private extension ReminderItem {
    func withDueDate(_ date: Date) -> Self {
        var reminder = self
        reminder.dueAt = date
        return reminder
    }
}
#endif
