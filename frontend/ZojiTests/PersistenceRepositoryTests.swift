import CloudKit
import SwiftData
import XCTest
@testable import Zoji

final class PersistenceRepositoryTests: XCTestCase {
    func testRecordTypesFollowSpeciesAndPreserveHistoricalSelections() {
        let birdTypes = RecordKind.healthCases(for: .bird)
        XCTAssertTrue(birdTypes.contains(PetSpecies.bird.defaultRecordKind))
        XCTAssertTrue(birdTypes.contains(.feeding))
        XCTAssertTrue(birdTypes.contains(.waterChange))
        XCTAssertTrue(birdTypes.contains(.molting))
        XCTAssertTrue(birdTypes.contains(.medicalVisit))
        XCTAssertTrue(birdTypes.contains(.medication))
        XCTAssertFalse(birdTypes.contains(.vaccine))
        XCTAssertFalse(birdTypes.contains(.internalDeworming))
        XCTAssertFalse(birdTypes.contains(.externalDeworming))
        XCTAssertFalse(birdTypes.contains(.life))
        for species in [PetSpecies.cat, .dog, .other] {
            let types = RecordKind.healthCases(for: species)
            XCTAssertTrue(types.contains(.vaccine))
            XCTAssertFalse(types.contains(where: \.isBirdCare))
        }
        XCTAssertTrue(RecordKind.healthCases(for: .bird, preserving: .vaccine).contains(.vaccine))
        XCTAssertTrue(RecordKind.healthCases(for: .cat, preserving: .feeding).contains(.feeding))
    }

    func testBirdRecordAndReminderCategoriesSurviveStorageBackupAndFamilyPayloads() async throws {
        let container = try makeContainer()
        let records = SwiftDataHealthRecordRepository(modelContainer: container)
        let reminders = SwiftDataReminderRepository(modelContainer: container)
        let pet = Pet(id: UUID(), name: "啾啾", species: .bird)
        let date = Date(timeIntervalSince1970: 1_700_000_000)
        for kind in RecordKind.birdCareCases {
            let record = HealthRecord(id: UUID(), petID: pet.id, kind: kind, title: kind.defaultTitle, occurredAt: date)
            let reminder = ReminderItem(id: UUID(), petID: pet.id, title: kind.defaultTitle, kind: kind, dueAt: date)
            try await records.save(record)
            try await reminders.save(reminder)
            for data in [try JSONEncoder().encode(record), try JSONEncoder().encode(reminder)] {
                let legacy = try JSONDecoder().decode(LegacyCustomCareItem.self, from: data)
                XCTAssertEqual(legacy.kind, .custom)
                let object = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
                XCTAssertEqual(object["recordCategory"] as? String, kind.rawValue)
            }
        }
        let savedRecords = try await records.listRecords(petID: pet.id)
        let savedReminders = try await reminders.listReminders(petID: pet.id)
        XCTAssertEqual(Set(savedRecords.map(\.kind)), Set(RecordKind.birdCareCases))
        XCTAssertEqual(Set(savedReminders.map(\.kind)), Set(RecordKind.birdCareCases))
        let archive = ZojiBackupArchive(selectedPetID: pet.id, pets: [pet], records: savedRecords, reminders: savedReminders)
        let restored = try ZojiBackupDocument.decode(ZojiBackupDocument.encode(archive))
        XCTAssertEqual(restored.records, savedRecords)
        XCTAssertEqual(restored.reminders, savedReminders)
        let payload = FamilyPetSharePayload(pet: pet, records: savedRecords, reminders: savedReminders)
        let shared = try JSONDecoder().decode(FamilyPetSharePayload.self, from: JSONEncoder().encode(payload))
        XCTAssertEqual(shared.records, savedRecords)
        XCTAssertEqual(shared.reminders, savedReminders)
    }

    func testOlderReminderPayloadWithoutCategoryStillDecodes() throws {
        let reminder = ReminderItem(
            id: UUID(), petID: UUID(), title: "旧提醒", kind: .vaccine,
            dueAt: Date(timeIntervalSince1970: 1_700_000_000), scheduleType: .calendarYears, intervalValue: 1
        )
        var object = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(reminder)) as? [String: Any])
        XCTAssertNil(object["recordCategory"])
        let original = try JSONDecoder().decode(ReminderItem.self, from: JSONSerialization.data(withJSONObject: object))
        XCTAssertEqual(original, reminder)
        object["recordCategory"] = "unknown-future-category"
        let future = try JSONDecoder().decode(ReminderItem.self, from: JSONSerialization.data(withJSONObject: object))
        XCTAssertEqual(future, reminder)
    }

    private struct LegacyCustomCareItem: Decodable {
        enum Kind: String, Decodable { case custom }
        let kind: Kind
    }

    func testBirdProfilePreservesSubgramHistoryAcrossSaveEditAndBackup() async throws {
        let container = try makeContainer()
        let repository = SwiftDataPetRepository(modelContainer: container)
        let original = Pet(
            id: UUID(), name: "啾啾", species: .bird, breed: "虎皮鹦鹉",
            weightKilograms: 0.0355,
            weightEntries: [WeightEntry(measuredAt: Date(timeIntervalSince1970: 1_700_000_000), kilograms: 0.0355)]
        )
        try await repository.save(original)
        var updated = original
        updated.weightKilograms = RegionalFormat.kilograms(fromDisplayedMass: 35.6, species: .bird)
        updated.weightEntries?.append(WeightEntry(measuredAt: Date(timeIntervalSince1970: 1_700_086_400), kilograms: 0.0356))
        try await repository.save(updated)
        let storedPets = try await repository.listPets()
        let saved = try XCTUnwrap(storedPets.first)
        XCTAssertEqual(saved.species, .bird)
        XCTAssertEqual(saved.avatarSymbol, "bird.fill")
        XCTAssertEqual(saved.weightEntries, updated.weightEntries)
        XCTAssertEqual(try XCTUnwrap(saved.weightKilograms), 0.0356, accuracy: 0.000_001)
        let archive = ZojiBackupArchive(selectedPetID: saved.id, pets: [saved], records: [], reminders: [])
        let restored = try ZojiBackupDocument.decode(ZojiBackupDocument.encode(archive))
        XCTAssertEqual(restored.pets, [saved])
        let payload = FamilyPetSharePayload(pet: saved, records: [], reminders: [])
        let decoded = try JSONDecoder().decode(FamilyPetSharePayload.self, from: JSONEncoder().encode(payload))
        XCTAssertEqual(decoded.pet, saved)
    }

    func testBirdEncodingKeepsLegacySpeciesReadableAndRestoresBirdCategory() throws {
        let pet = Pet(id: UUID(), name: "啾啾", species: .bird)
        let encoded = try JSONEncoder().encode(pet)
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: encoded) as? [String: Any])
        XCTAssertEqual(object["species"] as? String, "other")
        XCTAssertEqual(object["speciesCategory"] as? String, "bird")
        XCTAssertEqual(try JSONDecoder().decode(Pet.self, from: encoded), pet)
        for species in [PetSpecies.cat, .dog, .other] {
            let legacy = Pet(id: UUID(), name: "旧档案", species: species)
            let data = try JSONEncoder().encode(legacy)
            XCTAssertEqual(try JSONDecoder().decode(Pet.self, from: data), legacy)
        }
    }

    func testPetRepositorySavesUpdatesAndHardDeletes() async throws {
        let container = try makeContainer()
        let repository = SwiftDataPetRepository(modelContainer: container)
        let petID = UUID()
        let original = Pet(id: petID, name: "团子", species: .cat, breed: "英国短毛猫")

        try await repository.save(original)
        var pets = try await repository.listPets()
        XCTAssertEqual(pets.count, 1)
        XCTAssertEqual(pets.first?.name, "团子")

        var updated = original
        updated.name = "团团"
        updated.weightKilograms = 4.8
        try await repository.save(updated)
        pets = try await repository.listPets()
        XCTAssertEqual(pets.first?.name, "团团")
        XCTAssertEqual(pets.first?.weightKilograms, 4.8)

        try await repository.delete(petID: petID)
        pets = try await repository.listPets()
        XCTAssertTrue(pets.isEmpty)
        let context = ModelContext(container)
        XCTAssertTrue(try context.fetch(FetchDescriptor<PetEntity>()).isEmpty)
    }

    func testPetRepositoryPersistsArchivedAndMemorialStatus() async throws {
        let container = try makeContainer()
        let repository = SwiftDataPetRepository(modelContainer: container)
        var pet = Pet(id: UUID(), name: "团子", species: .cat)

        XCTAssertEqual(pet.resolvedProfileStatus, .active)
        pet.profileStatus = .archived
        try await repository.save(pet)
        var storedPets = try await repository.listPets()
        XCTAssertEqual(storedPets.first?.resolvedProfileStatus, .archived)

        pet.profileStatus = .memorial
        try await repository.save(pet)
        storedPets = try await repository.listPets()
        XCTAssertEqual(storedPets.first?.resolvedProfileStatus, .memorial)

        pet.profileStatus = nil
        try await repository.save(pet)
        storedPets = try await repository.listPets()
        XCTAssertEqual(storedPets.first?.resolvedProfileStatus, .active)
    }

    func testLegacyPetWithoutProfileStatusDecodesAsActive() throws {
        let pet = Pet(id: UUID(), name: "旧档案", species: .dog)
        let encoded = try JSONEncoder().encode(pet)
        var object = try XCTUnwrap(JSONSerialization.jsonObject(with: encoded) as? [String: Any])
        object.removeValue(forKey: "profileStatus")
        let legacyData = try JSONSerialization.data(withJSONObject: object)

        let decoded = try JSONDecoder().decode(Pet.self, from: legacyData)

        XCTAssertNil(decoded.profileStatus)
        XCTAssertEqual(decoded.resolvedProfileStatus, .active)
    }

    @MainActor
    func testAppStoreExcludesInactivePetsFromDailySelection() {
        let active = Pet(id: UUID(), name: "日常", species: .cat)
        var archived = Pet(id: UUID(), name: "归档", species: .dog)
        archived.profileStatus = .archived
        let store = AppStore(
            selectedPetID: archived.id,
            pets: [active, archived],
            reminders: [],
            records: [],
            hospitals: []
        )
        let familyStore = FamilySharingStore(restoredSharedPets: [])

        XCTAssertNil(store.selectedPet)
        XCTAssertEqual(store.activePets.map(\.id), [active.id])
        XCTAssertEqual(store.inactivePets.map(\.id), [archived.id])
        XCTAssertEqual(store.selectablePets(using: familyStore).map(\.id), [.local(active.id)])
    }

    @MainActor
    func testReloadSchedulesNotificationsOnlyForActivePets() async throws {
        let container = try makeContainer()
        let petRepository = SwiftDataPetRepository(modelContainer: container)
        let reminderRepository = SwiftDataReminderRepository(modelContainer: container)
        var reminderIDs: [PetProfileStatus: UUID] = [:]
        for status in [PetProfileStatus.active, .archived, .memorial] {
            let pet = Pet(id: UUID(), name: "\(status)", species: .cat, profileStatus: status)
            let reminder = ReminderItem(
                id: UUID(),
                petID: pet.id,
                title: "疫苗",
                kind: .vaccine,
                dueAt: Date().addingTimeInterval(86_400)
            )
            try await petRepository.save(pet)
            try await reminderRepository.save(reminder)
            reminderIDs[status] = reminder.id
        }
        let scheduler = SpyReminderNotificationScheduler()
        let store = AppStore(
            selectedPetID: nil,
            pets: [],
            reminders: [],
            records: [],
            hospitals: [],
            petRepository: petRepository,
            reminderRepository: reminderRepository,
            notificationScheduler: scheduler
        )

        await store.reloadPersistedData()

        XCTAssertEqual(store.reminders.count, 3)
        XCTAssertEqual(scheduler.scheduledIDs, [try XCTUnwrap(reminderIDs[.active])])

        // Every change plans again, so slots move between reminders at once.
        let archivedPetID = try XCTUnwrap(store.pets.first { $0.profileStatus == .archived }?.id)
        try await store.setPetProfileStatus(id: archivedPetID, status: .active)
        XCTAssertEqual(
            scheduler.scheduledIDs,
            [try XCTUnwrap(reminderIDs[.active]), try XCTUnwrap(reminderIDs[.archived])]
        )
        try await store.deleteReminder(id: XCTUnwrap(reminderIDs[.active]))
        XCTAssertEqual(scheduler.scheduledIDs, [try XCTUnwrap(reminderIDs[.archived])])
    }

    func testHealthRecordRepositoryPreservesImageAndPDFThenRemovesDeletedAttachment() async throws {
        let container = try makeContainer()
        let repository = SwiftDataHealthRecordRepository(modelContainer: container)
        let petID = UUID()
        let imageAttachment = HealthRecordAttachment(
            id: UUID(),
            kind: .image,
            data: Data([1, 2, 3]),
            originalName: "病例.jpg",
            createdAt: Date(timeIntervalSince1970: 1_700_000_000)
        )
        let pdfAttachment = HealthRecordAttachment(
            id: UUID(),
            kind: .pdf,
            data: Data([4, 5, 6]),
            originalName: "检查报告.pdf",
            createdAt: Date(timeIntervalSince1970: 1_700_000_001)
        )
        var record = HealthRecord(
            id: UUID(),
            petID: petID,
            kind: .medicalVisit,
            title: "腹泻复诊",
            occurredAt: Date(timeIntervalSince1970: 1_700_000_000),
            providerName: "示例动物医院",
            costCents: 12_345,
            currencyCode: "USD",
            timeZoneIdentifier: "America/Los_Angeles",
            notes: "精神状态恢复。",
            attachments: [imageAttachment, pdfAttachment]
        )

        try await repository.save(record)
        var records = try await repository.listRecords(petID: petID)
        XCTAssertEqual(records.first?.attachments.count, 2)
        XCTAssertEqual(records.first?.attachments.map(\.kind), [.image, .pdf])
        XCTAssertEqual(records.first?.attachments.last?.originalName, "检查报告.pdf")
        XCTAssertEqual(records.first?.attachments.map(\.data), [Data(), Data()])
        XCTAssertEqual(records.first?.costCents, 12_345)
        XCTAssertEqual(records.first?.currencyCode, "USD")
        XCTAssertEqual(records.first?.timeZoneIdentifier, "America/Los_Angeles")

        let completeRecord = try await repository.record(id: record.id)
        XCTAssertEqual(completeRecord?.attachments.map(\.data), [Data([1, 2, 3]), Data([4, 5, 6])])

        let completeRecords = try await repository.listRecords(
            petID: petID,
            includingAttachmentData: true
        )
        XCTAssertEqual(completeRecords.first?.attachments.map(\.data), [Data([1, 2, 3]), Data([4, 5, 6])])

        record.attachments = [pdfAttachment]
        try await repository.save(record)
        records = try await repository.listRecords(petID: petID)
        XCTAssertEqual(records.first?.attachments.map(\.id), [pdfAttachment.id])
        var context = ModelContext(container)
        XCTAssertEqual(
            try context.fetch(FetchDescriptor<HealthRecordAttachmentEntity>()).map(\.id),
            [pdfAttachment.id]
        )

        try await repository.delete(recordID: record.id)
        records = try await repository.listRecords(petID: petID)
        XCTAssertTrue(records.isEmpty)
        context = ModelContext(container)
        XCTAssertTrue(try context.fetch(FetchDescriptor<HealthRecordEntity>()).isEmpty)
        XCTAssertTrue(try context.fetch(FetchDescriptor<HealthRecordAttachmentEntity>()).isEmpty)
    }

    func testLifeRecordPersistsTextLocationAndPhotos() async throws {
        let container = try makeContainer()
        let repository = SwiftDataHealthRecordRepository(modelContainer: container)
        let photo = HealthRecordAttachment(
            kind: .image,
            data: Data([9, 8, 7]),
            originalName: "life-photo.jpg"
        )
        let record = HealthRecord(
            id: UUID(),
            petID: UUID(),
            kind: .life,
            title: "今天去了公园",
            occurredAt: Date(timeIntervalSince1970: 1_700_000_000),
            providerName: "城市公园",
            notes: "今天去了公园，玩得很开心。",
            attachments: [photo]
        )

        try await repository.save(record)

        let fetched = try await repository.record(id: record.id)
        let stored = try XCTUnwrap(fetched)
        XCTAssertEqual(stored.kind, .life)
        XCTAssertEqual(stored.providerName, "城市公园")
        XCTAssertEqual(stored.notes, "今天去了公园，玩得很开心。")
        XCTAssertEqual(stored.attachments, [photo])
        XCTAssertFalse(RecordKind.healthCases.contains(.life))
    }

    func testLifeRecordEncodingFallsBackToCustomForLegacyReaders() throws {
        let record = HealthRecord(
            id: UUID(),
            petID: UUID(),
            kind: .life,
            title: "公园散步",
            occurredAt: Date(timeIntervalSince1970: 1_700_000_000),
            notes: "今天玩得很开心。"
        )

        let encoded = try JSONEncoder().encode(record)
        var object = try XCTUnwrap(JSONSerialization.jsonObject(with: encoded) as? [String: Any])
        XCTAssertEqual(object["kind"] as? String, RecordKind.custom.rawValue)
        XCTAssertEqual(object["recordCategory"] as? String, RecordKind.life.rawValue)

        let currentDecoded = try JSONDecoder().decode(HealthRecord.self, from: encoded)
        XCTAssertEqual(currentDecoded.kind, .life)

        object.removeValue(forKey: "recordCategory")
        let legacyView = try JSONSerialization.data(withJSONObject: object)
        let legacyDecoded = try JSONDecoder().decode(HealthRecord.self, from: legacyView)
        XCTAssertEqual(legacyDecoded.kind, .custom)
        XCTAssertEqual(legacyDecoded.title, record.title)
        XCTAssertEqual(legacyDecoded.notes, record.notes)
    }

    func testReminderRepositoryPreservesCompletionStateAndHardDeletes() async throws {
        let container = try makeContainer()
        let repository = SwiftDataReminderRepository(modelContainer: container)
        let completedAt = Date(timeIntervalSince1970: 1_700_000_000)
        let reminder = ReminderItem(
            id: UUID(),
            petID: UUID(),
            title: "洗澡护理",
            kind: .bathGrooming,
            dueAt: Date(timeIntervalSince1970: 1_702_592_000),
            scheduleType: .intervalDays,
            intervalValue: 30,
            advanceDays: [3, 1, 0],
            isEnabled: true,
            lastCompletedAt: completedAt
        )

        try await repository.save(reminder)
        var reminders = try await repository.listReminders(petID: reminder.petID)
        let stored = try XCTUnwrap(reminders.first)
        XCTAssertEqual(stored.intervalValue, 30)
        XCTAssertEqual(stored.advanceDays, [3, 1, 0])
        XCTAssertEqual(stored.lastCompletedAt, completedAt)

        try await repository.delete(reminderID: reminder.id)
        reminders = try await repository.listReminders(petID: reminder.petID)
        XCTAssertTrue(reminders.isEmpty)
        let context = ModelContext(container)
        XCTAssertTrue(try context.fetch(FetchDescriptor<ReminderRuleEntity>()).isEmpty)
    }

    func testHealthRecordRepositoryPurgesLegacySoftDeletesAndTheirAttachments() async throws {
        let container = try makeContainer()
        let context = ModelContext(container)
        let recordID = UUID()
        let legacyRecord = HealthRecordEntity(
            id: recordID,
            petID: UUID(),
            kind: .custom,
            title: "Legacy deleted record",
            occurredAt: Date()
        )
        legacyRecord.deletedAt = Date()
        let deletedRecordAttachment = HealthRecordAttachmentEntity(
            id: UUID(),
            recordID: recordID,
            kind: .image,
            data: Data([1, 2, 3]),
            originalName: "legacy.jpg"
        )
        context.insert(legacyRecord)
        context.insert(deletedRecordAttachment)
        try context.save()

        let repository = SwiftDataHealthRecordRepository(modelContainer: container)
        try await repository.purgeLegacySoftDeletedEntities()

        let verificationContext = ModelContext(container)
        XCTAssertTrue(try verificationContext.fetch(FetchDescriptor<HealthRecordEntity>()).isEmpty)
        XCTAssertTrue(
            try verificationContext.fetch(FetchDescriptor<HealthRecordAttachmentEntity>()).isEmpty
        )
    }

    @MainActor
    func testOutdatedSharedCopyDeletesNothingAndUploadsWhatIsMissing() async throws {
        let local = try await makeLocalFamilyPet()
        var stalePet = local.pet
        stalePet.weightEntries = [local.pet.sortedWeightEntries[0]]
        var staleRecord = local.records[0]
        staleRecord.attachments = [staleRecord.attachments[0]]
        let stale = FamilyPetSharePayload(
            pet: stalePet, records: [staleRecord], reminders: [local.reminders[0]]
        )

        let applied = try await local.store.applyOwnedFamilyPayload(
            stale, zone: zoneState(of: stale), isRestoreComplete: true
        )

        let missing = try XCTUnwrap(applied)
        XCTAssertEqual(missing, FamilyMissingEntries(
            weightIDs: [local.pet.sortedWeightEntries[1].id],
            recordIDs: [local.records[1].id],
            attachmentIDs: [local.records[0].id: [local.records[0].attachments[1].id]],
            reminderIDs: [local.reminders[1].id]
        ))
        let changes = try await local.store.changesUploading(missing, petID: local.pet.id, to: familyLocation)
        XCTAssertEqual(Set(changes.map(\.entityID)), [
            local.pet.id, local.records[0].id, local.records[1].id, local.reminders[1].id
        ])
        // The family renamed the record and the pet, which must survive.
        for change in changes {
            if let record = change.healthRecord {
                var server = record
                server.title = "family"
                server.attachments = record.id == staleRecord.id ? staleRecord.attachments : []
                let merged = FamilySharingService.mergingHealthRecordChange(
                    server: server, desired: record, base: change.baseHealthRecord
                )
                XCTAssertEqual(merged.title, "family")
                if record.id == staleRecord.id {
                    XCTAssertEqual(merged.attachments, local.records[0].attachments)
                }
            }
            if let pet = change.pet {
                var server = stalePet
                server.name = "family"
                let merged = FamilySharingService.mergingPetChange(server: server, desired: pet, base: change.basePet)
                XCTAssertEqual(merged.name, "family")
                XCTAssertEqual(merged.weightEntries, local.pet.weightEntries)
                XCTAssertEqual(merged.weightKilograms, 13)
            }
        }
        try await assertStored(local, records: local.records, reminders: local.reminders, weights: 2)
    }

    @MainActor
    func testFamilyDeletionsReachTheOwnerAndAreNotUploadedAgain() async throws {
        let local = try await makeLocalFamilyPet()
        var pet = local.pet
        pet.weightEntries = [local.pet.sortedWeightEntries[0]]
        var record = local.records[0]
        let deletedAttachment = record.attachments.removeLast()
        let payload = FamilyPetSharePayload(pet: pet, records: [record], reminders: [local.reminders[0]])
        let zone = zoneState(
            of: payload,
            reportedDeletions: [
                "health_\(local.records[1].id)",
                "attachment_\(deletedAttachment.id)",
                "reminder_\(local.reminders[1].id)",
            ],
            previousWeightIDs: Set(local.pet.sortedWeightEntries.map(\.id))
        )

        let missing = try await local.store.applyOwnedFamilyPayload(payload, zone: zone, isRestoreComplete: true)

        XCTAssertEqual(missing, FamilyMissingEntries())
        try await assertStored(local, records: [record], reminders: [local.reminders[0]], weights: 1)
    }

    @MainActor
    func testMissingEntriesAreUploadedAsStoredNow() async throws {
        let local = try await makeLocalFamilyPet()
        let missing = FamilyMissingEntries(
            recordIDs: Set(local.records.map(\.id)),
            reminderIDs: Set(local.reminders.map(\.id))
        )
        try await local.store.deleteReminder(id: local.reminders[0].id)
        let recordRepository = SwiftDataHealthRecordRepository(modelContainer: local.container)
        try await recordRepository.delete(recordID: local.records[0].id)
        var edited = local.records[1]
        edited.title = "edited"
        try await recordRepository.save(edited)

        let changes = try await local.store.changesUploading(missing, petID: local.pet.id, to: familyLocation)

        XCTAssertEqual(Set(changes.map(\.entityID)), [edited.id, local.reminders[1].id])
        XCTAssertEqual(changes.compactMap(\.healthRecord?.title), ["edited"])

        // The device that completed a reminder uploads the record itself.
        func completion(daysAgo: Double) -> HealthRecord {
            HealthRecord(
                id: UUID(), petID: local.pet.id, kind: .vaccine, title: "done",
                occurredAt: Date().addingTimeInterval(-daysAgo * 86_400),
                notes: HealthRecord.reminderCompletionNoteMarker
            )
        }
        let recent = completion(daysAgo: 1)
        let old = completion(daysAgo: 30)
        try await recordRepository.save(recent)
        try await recordRepository.save(old)
        let completions = try await local.store.changesUploading(
            FamilyMissingEntries(recordIDs: [recent.id, old.id]), petID: local.pet.id, to: familyLocation
        )
        XCTAssertEqual(completions.map(\.entityID), [old.id])
    }

    @MainActor
    func testPhotoInTheLegacyFieldSurvivesAnOutdatedSharedCopy() async throws {
        let local = try await makeLocalFamilyPet()
        let context = ModelContext(local.container)
        let legacy = HealthRecordEntity(
            id: UUID(), petID: local.pet.id, kind: .custom, title: "legacy", occurredAt: Date()
        )
        legacy.caseImageData = Data([9])
        context.insert(legacy)
        try context.save()
        let shared = HealthRecord(
            id: legacy.id, petID: local.pet.id, kind: .custom, title: "legacy", occurredAt: legacy.occurredAt
        )
        let payload = FamilyPetSharePayload(
            pet: local.pet, records: local.records + [shared], reminders: local.reminders
        )

        let missing = try await local.store.applyOwnedFamilyPayload(
            payload, zone: zoneState(of: payload), isRestoreComplete: true
        )

        XCTAssertEqual(missing?.attachmentIDs, [legacy.id: [legacy.id]])
        let stored = try await SwiftDataHealthRecordRepository(modelContainer: local.container).record(id: legacy.id)
        XCTAssertEqual(stored?.attachments.map(\.data), [Data([9])])
    }

    @MainActor
    func testNothingIsAppliedBeforeTheInitialRestoreIsComplete() async throws {
        let local = try await makeLocalFamilyPet()
        let empty = FamilyPetSharePayload(pet: local.pet, records: [], reminders: [])
        let zone = zoneState(of: empty, reportedDeletions: local.records.map { "health_\($0.id)" })

        let missing = try await local.store.applyOwnedFamilyPayload(empty, zone: zone, isRestoreComplete: false)

        XCTAssertNil(missing)
        try await assertStored(local, records: local.records, reminders: local.reminders, weights: 2)
    }

    @MainActor
    func testUnreadableSharedEntryIsNeitherDeletedNorUploaded() async throws {
        let local = try await makeLocalFamilyPet()
        let payload = FamilyPetSharePayload(
            pet: local.pet, records: [local.records[0]], reminders: local.reminders
        )
        let zone = FamilyOwnedZoneState(
            location: familyLocation,
            presentRecordNames: ["health_\(local.records[1].id)"],
            // Deleted and shared again since the last checkpoint.
            reportedDeletions: ["health_\(local.records[1].id)"],
            sharedWeightEntryIDs: [],
            previous: nil,
            changeToken: nil
        )

        let missing = try await local.store.applyOwnedFamilyPayload(payload, zone: zone, isRestoreComplete: true)

        XCTAssertEqual(missing, FamilyMissingEntries())
        try await assertStored(local, records: local.records, reminders: local.reminders, weights: 2)
    }

    /// The record page reads the record again whenever its entry in the store
    /// changes, so every edit has to change it, even one of the photos alone.
    @MainActor
    func testEveryEditChangesTheStoredEntryAndIsReadBack() async throws {
        let local = try await makeLocalFamilyPet()
        let record = local.records[0]
        let photo = HealthRecordAttachment(data: Data([7]), createdAt: record.occurredAt.addingTimeInterval(60))
        let before = local.store.records.first { $0.id == record.id }

        try await local.store.updateHealthRecord(
            id: record.id, kind: record.kind, title: record.title, occurredAt: record.occurredAt,
            providerName: nil, costCents: nil, attachments: record.attachments + [photo]
        )

        XCTAssertNotEqual(local.store.records.first { $0.id == record.id }, before)
        let readBack = try await local.store.healthRecordWithAttachments(id: record.id)
        XCTAssertEqual(readBack?.attachments, record.attachments + [photo])
    }

    @MainActor
    func testAttachmentArrivingBeforeItsRecordSurvivesTheLaunchCleanup() async throws {
        let container = try makeContainer()
        let context = ModelContext(container)
        let pet = Pet(id: UUID(), name: "布布", species: .dog)
        let recordID = UUID()
        try await SwiftDataPetRepository(modelContainer: container).save(pet)
        context.insert(HealthRecordAttachmentEntity(
            id: UUID(), recordID: recordID, kind: .image, data: Data([1]), originalName: "a.jpg"
        ))
        try context.save()
        await makeStore(container).reloadPersistedData()

        context.insert(HealthRecordEntity(
            id: recordID, petID: pet.id, kind: .custom, title: "复诊", occurredAt: Date()
        ))
        try context.save()
        let store = makeStore(container)
        await store.reloadPersistedData()

        XCTAssertEqual(store.records.map(\.id), [recordID])
        XCTAssertEqual(store.records.first?.attachments.count, 1)
    }

    @MainActor
    func testEntriesArrivingBeforeTheirPetSurviveTheLaunchCleanup() async throws {
        let container = try makeContainer()
        let pet = Pet(
            id: UUID(), name: "布布", species: .dog,
            weightEntries: [WeightEntry(measuredAt: Date(), kilograms: 12)]
        )
        let record = HealthRecord(
            id: UUID(), petID: pet.id, kind: .custom, title: "复诊", occurredAt: Date(),
            attachments: [HealthRecordAttachment(data: Data([1]))]
        )
        let reminder = ReminderItem(
            id: UUID(), petID: pet.id, sourceRecordID: UUID(), title: "疫苗", kind: .vaccine, dueAt: Date()
        )
        try await SwiftDataHealthRecordRepository(modelContainer: container).save(record)
        try await SwiftDataReminderRepository(modelContainer: container).save(reminder)
        await makeStore(container).reloadPersistedData()

        try await SwiftDataPetRepository(modelContainer: container).save(pet)
        let store = makeStore(container)
        await store.reloadPersistedData()

        XCTAssertEqual(store.records.map(\.id), [record.id])
        XCTAssertEqual(store.records.first?.attachments.count, 1)
        XCTAssertEqual(store.reminders.map(\.id), [reminder.id])
        XCTAssertEqual(store.pets.first?.weightEntries?.count, 1)
    }

    func testDuplicateEntriesAreListedOnceWithTheLatestContentAndNothingIsDeleted() async throws {
        let container = try makeContainer()
        let context = ModelContext(container)
        let petID = UUID()
        let recordID = UUID()
        let attachmentID = UUID()
        let reminderID = UUID()
        let formerPetID = UUID()
        // The outdated copy comes first in every sort order.
        let now = Date()
        for (title, updatedAt) in [("old", now.addingTimeInterval(-3_600)), ("new", now)] {
            let createdAt = title == "old" ? now.addingTimeInterval(-7_200) : now
            let pet = PetEntity(id: petID, ownerID: PrivateDataScope.ownerID, name: title, species: .cat)
            pet.createdAt = createdAt
            pet.updatedAt = updatedAt
            let record = HealthRecordEntity(
                id: recordID, petID: petID, kind: .custom, title: title,
                occurredAt: title == "old" ? now : now.addingTimeInterval(-60)
            )
            record.updatedAt = updatedAt
            let attachment = HealthRecordAttachmentEntity(
                id: attachmentID, recordID: recordID, kind: .image, data: Data(title.utf8), originalName: title,
                createdAt: createdAt
            )
            attachment.updatedAt = updatedAt
            let reminder = ReminderRuleEntity(
                id: reminderID,
                petID: title == "new" ? petID : formerPetID,
                kind: .vaccine,
                scheduleType: .oneOff,
                dueAt: updatedAt
            )
            reminder.title = title
            reminder.updatedAt = updatedAt
            context.insert(pet)
            context.insert(record)
            context.insert(attachment)
            context.insert(reminder)
        }
        try context.save()
        let pets = SwiftDataPetRepository(modelContainer: container)
        let records = SwiftDataHealthRecordRepository(modelContainer: container)
        let reminders = SwiftDataReminderRepository(modelContainer: container)

        let listedPets = try await pets.listPets()
        let listedRecords = try await records.listRecords(petID: petID, includingAttachmentData: true)
        let listedReminders = try await reminders.listReminders(petID: petID)
        let formerReminders = try await reminders.listReminders(petID: formerPetID)
        let detail = try await records.record(id: recordID)
        XCTAssertEqual(listedPets.map(\.name), ["new"])
        XCTAssertEqual(listedRecords.map(\.title), ["new"])
        XCTAssertEqual(listedRecords.first?.attachments.map(\.data), [Data("new".utf8)])
        XCTAssertEqual(listedReminders.map(\.title), ["new"])
        XCTAssertTrue(formerReminders.isEmpty)
        XCTAssertEqual(detail?.title, "new")

        let counts = try await pets.duplicateCounts() + records.duplicateCounts() + reminders.duplicateCounts()
        XCTAssertEqual(counts, DuplicateCounts(pets: 1, records: 1, attachments: 1, reminders: 1))

        // The former pet does not own the reminder, so deleting it changes nothing.
        try await reminders.deleteAll(petID: formerPetID)
        let kept = try await reminders.listReminders(petID: petID)
        XCTAssertEqual(kept.map(\.title), ["new"])
        // Deleting the current pet must not hand the old copy back to the former one.
        try await reminders.deleteAll(petID: petID)
        let resurfaced = try await reminders.listReminders(petID: formerPetID)
        XCTAssertTrue(resurfaced.isEmpty)
        try await pets.delete(petID: petID)
        let petsAfterDelete = try await pets.listPets()
        XCTAssertTrue(petsAfterDelete.isEmpty)
    }

    func testSavingAndDeletingAnEntryWithDuplicates() async throws {
        let container = try makeContainer()
        let context = ModelContext(container)
        let petID = UUID()
        let recordID = UUID()
        let attachmentID = UUID()
        for _ in 0 ..< 2 {
            let record = HealthRecordEntity(
                id: recordID, petID: petID, kind: .custom, title: "old", occurredAt: Date()
            )
            // Written by a device whose clock runs ahead.
            record.updatedAt = Date().addingTimeInterval(3_600)
            context.insert(record)
            let attachment = HealthRecordAttachmentEntity(
                id: attachmentID, recordID: recordID, kind: .image, data: Data([1]), originalName: "a"
            )
            attachment.updatedAt = record.updatedAt
            context.insert(attachment)
        }
        try context.save()
        let repository = SwiftDataHealthRecordRepository(modelContainer: container)

        // Saving used to crash here because of the repeated attachment ID.
        let stored = try await repository.record(id: recordID)
        var edited = try XCTUnwrap(stored)
        edited.title = "edited"
        edited.attachments[0].data = Data([2])
        try await repository.save(edited)
        let afterSave = try await repository.listRecords(petID: petID, includingAttachmentData: true)
        XCTAssertEqual(afterSave.map(\.title), ["edited"])
        XCTAssertEqual(afterSave.first?.attachments.map(\.data), [Data([2])])
        let counts = try await repository.duplicateCounts()
        XCTAssertEqual(counts, DuplicateCounts(records: 1, attachments: 1))

        try await repository.delete(recordID: recordID)
        let afterDelete = try await repository.listRecords(petID: petID)
        XCTAssertTrue(afterDelete.isEmpty)
    }

    @MainActor
    private func makeStore(_ container: ModelContainer) -> AppStore {
        AppStore(
            selectedPetID: nil,
            pets: [],
            reminders: [],
            records: [],
            hospitals: [],
            petRepository: SwiftDataPetRepository(modelContainer: container),
            healthRecordRepository: SwiftDataHealthRecordRepository(modelContainer: container),
            reminderRepository: SwiftDataReminderRepository(modelContainer: container)
        )
    }

    private struct LocalFamilyPet {
        let container: ModelContainer
        let store: AppStore
        let pet: Pet
        let records: [HealthRecord]
        let reminders: [ReminderItem]
    }

    private var familyLocation: FamilyShareLocation {
        FamilyShareLocation(zoneName: "zone", zoneOwnerName: "owner", databaseScope: .ownerPrivate)
    }

    /// Two weights, two records (with two and one attachments) and two reminders.
    @MainActor
    private func makeLocalFamilyPet() async throws -> LocalFamilyPet {
        let container = try makeContainer()
        let start = Date(timeIntervalSince1970: 1_780_000_000)
        let pet = Pet(
            id: UUID(), name: "布布", species: .dog, weightKilograms: 13,
            weightEntries: [
                WeightEntry(measuredAt: start, kilograms: 12),
                WeightEntry(measuredAt: start.addingTimeInterval(86_400), kilograms: 13),
            ]
        )
        let records = [2, 1].map { count in
            HealthRecord(
                id: UUID(), petID: pet.id, kind: .custom, title: "\(count)", occurredAt: start,
                attachments: (0 ..< count).map {
                    HealthRecordAttachment(
                        data: Data([UInt8($0 + 1)]), createdAt: start.addingTimeInterval(Double($0))
                    )
                }
            )
        }
        let reminders = ["a", "b"].map {
            ReminderItem(id: UUID(), petID: pet.id, title: $0, kind: .vaccine, dueAt: start)
        }
        try await SwiftDataPetRepository(modelContainer: container).save(pet)
        let recordRepository = SwiftDataHealthRecordRepository(modelContainer: container)
        for record in records { try await recordRepository.save(record) }
        let reminderRepository = SwiftDataReminderRepository(modelContainer: container)
        for reminder in reminders { try await reminderRepository.save(reminder) }
        let store = makeStore(container)
        await store.reloadPersistedData()
        return LocalFamilyPet(container: container, store: store, pet: pet, records: records, reminders: reminders)
    }

    private func zoneState(
        of payload: FamilyPetSharePayload,
        reportedDeletions: [String] = [],
        previousWeightIDs: Set<UUID>? = nil
    ) -> FamilyOwnedZoneState {
        FamilyOwnedZoneState(
            location: familyLocation,
            presentRecordNames: payload.records.flatMap { record in
                ["health_\(record.id)"] + record.attachments.map { "attachment_\($0.id)" }
            } + payload.reminders.map { "reminder_\($0.id)" },
            reportedDeletions: reportedDeletions,
            sharedWeightEntryIDs: Set(payload.pet.sortedWeightEntries.map(\.id)),
            previous: previousWeightIDs.map { FamilyZoneCheckpoint(weightEntryIDs: $0) },
            changeToken: nil
        )
    }

    /// Checks both the store on disk and what the app shows.
    @MainActor
    private func assertStored(
        _ local: LocalFamilyPet,
        records: [HealthRecord],
        reminders: [ReminderItem],
        weights: Int,
        line: UInt = #line
    ) async throws {
        let stored = try await SwiftDataHealthRecordRepository(modelContainer: local.container)
            .listRecords(petID: local.pet.id, includingAttachmentData: true)
        let storedReminders = try await SwiftDataReminderRepository(modelContainer: local.container)
            .listReminders(petID: local.pet.id)
        let pets = try await SwiftDataPetRepository(modelContainer: local.container).listPets()
        let expected = Dictionary(uniqueKeysWithValues: records.map { ($0.id, $0.attachments) })
        XCTAssertEqual(
            Dictionary(uniqueKeysWithValues: stored.map { ($0.id, $0.attachments) }), expected, line: line
        )
        XCTAssertEqual(Set(storedReminders.map(\.id)), Set(reminders.map(\.id)), line: line)
        XCTAssertEqual(pets.first?.weightEntries?.count, weights, line: line)
        XCTAssertEqual(
            Dictionary(uniqueKeysWithValues: local.store.records.map { ($0.id, $0.attachments.map(\.id)) }),
            expected.mapValues { $0.map(\.id) },
            line: line
        )
        XCTAssertEqual(Set(local.store.reminders.map(\.id)), Set(reminders.map(\.id)), line: line)
        XCTAssertEqual(local.store.pets.first?.weightEntries?.count, weights, line: line)
    }

    private func makeContainer() throws -> ModelContainer {
        let schema = Schema([
            PetEntity.self,
            HealthRecordEntity.self,
            HealthRecordAttachmentEntity.self,
            ReminderRuleEntity.self
        ])
        let configuration = ModelConfiguration(
            schema: schema,
            isStoredInMemoryOnly: true,
            cloudKitDatabase: .none
        )
        return try ModelContainer(for: schema, configurations: [configuration])
    }
}

@MainActor
private final class SpyReminderNotificationScheduler: ReminderNotificationScheduling {
    private(set) var scheduledIDs: Set<UUID> = []

    func requestAuthorization() async -> Bool { true }

    func replaceAllNotifications(with notifications: [PlannedReminderNotification]) async throws {
        scheduledIDs = Set(notifications.map(\.reminderID))
    }
}

final class FamilyPetSharePayloadTests: XCTestCase {
    func testAttachmentHydrationSelectsOnlyTheEditedHealthRecordsAssets() {
        let zoneID = CKRecordZone.ID(zoneName: "test-zone", ownerName: "owner")
        let targetHealthID = UUID()
        let otherHealthID = UUID()
        let targetAttachmentID = CKRecord.ID(recordName: "target-attachment", zoneID: zoneID)
        let otherAttachmentID = CKRecord.ID(recordName: "other-attachment", zoneID: zoneID)
        let bodyID = CKRecord.ID(recordName: "health-body", zoneID: zoneID)

        let targetAttachment = CKRecord(
            recordType: "ZojiFamilyAttachment",
            recordID: targetAttachmentID
        )
        targetAttachment["healthRecordID"] = targetHealthID.uuidString as CKRecordValue
        let otherAttachment = CKRecord(
            recordType: "ZojiFamilyAttachment",
            recordID: otherAttachmentID
        )
        otherAttachment["healthRecordID"] = otherHealthID.uuidString as CKRecordValue
        let body = CKRecord(recordType: "ZojiFamilyHealthRecord", recordID: bodyID)

        let selected = FamilySharingService.attachmentRecordIDs(
            for: targetHealthID,
            in: [
                targetAttachmentID: targetAttachment,
                otherAttachmentID: otherAttachment,
                bodyID: body,
            ]
        )

        XCTAssertEqual(selected, [targetAttachmentID])
    }

    func testMergingContentWithRepeatedIDsDoesNotCrash() {
        let entry = WeightEntry(measuredAt: Date(), kilograms: 4)
        let pet = Pet(id: UUID(), name: "a", species: .cat, weightEntries: [entry, entry])
        let merged = FamilySharingService.mergingPetChange(server: pet, desired: pet, base: pet)
        XCTAssertEqual(merged.weightEntries, [entry])

        let attachment = HealthRecordAttachment(data: Data([1]))
        let record = HealthRecord(
            id: UUID(), petID: pet.id, kind: .custom, title: "t", occurredAt: Date(),
            attachments: [attachment, attachment]
        )
        for base in [nil, record] {
            let merged = FamilySharingService.mergingHealthRecordChange(server: record, desired: record, base: base)
            XCTAssertEqual(merged.attachments, [attachment])
        }
    }

    func testPayloadContainsOnlyTheSelectedPetsDataAndAttachments() throws {
        let selectedPet = Pet(id: UUID(), name: "团子", species: .cat)
        let otherPet = Pet(id: UUID(), name: "毛毛", species: .dog)
        let selectedRecord = HealthRecord(
            id: UUID(),
            petID: selectedPet.id,
            kind: .medicalVisit,
            title: "复诊",
            occurredAt: Date(timeIntervalSince1970: 1_700_000_000),
            attachments: [
                HealthRecordAttachment(
                    kind: .pdf,
                    data: Data([1, 2, 3]),
                    originalName: "检查报告.pdf"
                )
            ]
        )
        let otherRecord = HealthRecord(
            id: UUID(),
            petID: otherPet.id,
            kind: .vaccine,
            title: "其他宠物的疫苗",
            occurredAt: Date()
        )
        let selectedReminder = ReminderItem(
            id: UUID(),
            petID: selectedPet.id,
            title: "下次复诊",
            kind: .medicalVisit,
            dueAt: Date(timeIntervalSince1970: 1_710_000_000)
        )
        let otherReminder = ReminderItem(
            id: UUID(),
            petID: otherPet.id,
            title: "其他宠物的驱虫",
            kind: .internalDeworming,
            dueAt: Date()
        )

        let payload = FamilyPetSharePayload(
            pet: selectedPet,
            records: [selectedRecord, otherRecord],
            reminders: [selectedReminder, otherReminder]
        )

        try payload.validate()
        XCTAssertEqual(payload.pet.id, selectedPet.id)
        XCTAssertEqual(payload.records.map(\.id), [selectedRecord.id])
        XCTAssertEqual(payload.records.first?.attachments.first?.data, Data([1, 2, 3]))
        XCTAssertEqual(payload.reminders.map(\.id), [selectedReminder.id])
    }

    func testPayloadRejectsCrossPetRelationshipsAfterDecodingOrMutation() {
        let pet = Pet(id: UUID(), name: "团子", species: .cat)
        var payload = FamilyPetSharePayload(pet: pet, records: [], reminders: [])
        payload.records = [
            HealthRecord(
                id: UUID(),
                petID: UUID(),
                kind: .custom,
                title: "不属于团子的记录",
                occurredAt: Date()
            )
        ]

        XCTAssertThrowsError(try payload.validate()) { error in
            XCTAssertEqual(error as? FamilySharingError, .invalidPayload)
        }
    }

    func testPendingFamilyChangesKeepLatestEditAndSurviveRelaunch() async throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("ZojiFamilyQueueTests-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }

        let petID = UUID()
        let location = FamilyShareLocation(
            zoneName: "ZojiPet_\(petID.uuidString)",
            zoneOwnerName: "owner",
            databaseScope: .shared
        )
        let first = Pet(id: petID, name: "布布", species: .dog)
        var latest = first
        latest.name = "布丁"

        let firstStore = FamilySharingLocalStore(directory: directory)
        try await firstStore.enqueue(.save(first, at: location))
        try await firstStore.enqueue(.save(latest, at: location))

        let firstCount = try await firstStore.pendingCount()
        let firstPendingName = try await firstStore.nextPendingChange()?.pet?.name
        XCTAssertEqual(firstCount, 1)
        XCTAssertEqual(firstPendingName, "布丁")

        let relaunchedStore = FamilySharingLocalStore(directory: directory)
        let relaunchedCount = try await relaunchedStore.pendingCount()
        let relaunchedPendingName = try await relaunchedStore.nextPendingChange()?.pet?.name
        XCTAssertEqual(relaunchedCount, 1)
        XCTAssertEqual(relaunchedPendingName, "布丁")
    }

    func testSharedPetCacheSurvivesRelaunch() async throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("ZojiFamilyCacheTests-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }

        let pet = Pet(id: UUID(), name: "布布", species: .dog)
        let sharedPet = FamilySharedPet(
            location: FamilyShareLocation(
                zoneName: "ZojiPet_\(pet.id.uuidString)",
                zoneOwnerName: "owner",
                databaseScope: .shared
            ),
            ownerName: "家人",
            role: .editor,
            payload: FamilyPetSharePayload(pet: pet, records: [], reminders: [])
        )

        let firstStore = FamilySharingLocalStore(directory: directory)
        try await firstStore.upsertCachedPet(sharedPet)

        let relaunchedStore = FamilySharingLocalStore(directory: directory)
        let cached = try await relaunchedStore.cachedSharedPets()
        XCTAssertEqual(cached.map(\.pet.name), ["布布"])
        XCTAssertEqual(cached.first?.role, .editor)
    }

    @MainActor
    func testFamilyStoreRestoresSharedPetBeforeCloudRefresh() throws {
        let defaultsName = "ZojiFamilySelectionTests-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: defaultsName))
        defer { defaults.removePersistentDomain(forName: defaultsName) }

        let pet = Pet(id: UUID(), name: "布布", species: .dog)
        let sharedPet = FamilySharedPet(
            location: FamilyShareLocation(
                zoneName: "ZojiPet_\(pet.id.uuidString)",
                zoneOwnerName: "owner",
                databaseScope: .shared
            ),
            ownerName: "家人",
            role: .editor,
            payload: FamilyPetSharePayload(pet: pet, records: [], reminders: [])
        )

        let store = FamilySharingStore(
            restoredSharedPets: [sharedPet],
            selectionDefaults: defaults
        )

        XCTAssertEqual(store.selectedSharedPet?.pet.name, "布布")
        store.resolveLaunchSelection(hasPrivatePets: false)
        XCTAssertEqual(defaults.string(forKey: "familySharing.selectedSharedPetID"), sharedPet.id)
    }

    @MainActor
    func testHospitalViewModelDefersFavoriteLoadingAndActivatesOnlyOnce() throws {
        let defaultsName = "ZojiHospitalFavoriteTests-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: defaultsName))
        defer { defaults.removePersistentDomain(forName: defaultsName) }

        let favorite = HospitalSummary(
            id: "hospital-1",
            name: "示例宠物医院",
            address: "上海市",
            latitude: 31.23,
            longitude: 121.47,
            distanceMeters: 800,
            isFavorite: true
        )
        let favoriteStore = HospitalFavoriteStore(
            defaults: defaults,
            ubiquitousStore: nil
        )
        favoriteStore.save([favorite])
        let storedSnapshot = defaults.data(forKey: "zoji.favorite-hospitals.v3")

        let model = HospitalsViewModel(favoriteStore: favoriteStore)
        XCTAssertTrue(model.favorites.isEmpty)

        model.activate()
        XCTAssertEqual(model.favorites.map(\.id), [favorite.id])
        XCTAssertEqual(defaults.data(forKey: "zoji.favorite-hospitals.v3"), storedSnapshot)

        model.activate()
        XCTAssertEqual(model.favorites.map(\.id), [favorite.id])
        XCTAssertEqual(defaults.data(forKey: "zoji.favorite-hospitals.v3"), storedSnapshot)
    }

    func testRevokedOwnedShareRemovesStaleLocationAndQueuedWrites() async throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("ZojiFamilyOwnerTests-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }

        let pet = Pet(id: UUID(), name: "布布", species: .dog)
        let location = FamilyShareLocation(
            zoneName: "ZojiPet_\(pet.id.uuidString)",
            zoneOwnerName: "owner",
            databaseScope: .ownerPrivate
        )
        let store = FamilySharingLocalStore(directory: directory)
        try await store.registerOwned([pet.id: location])
        try await store.enqueue(.save(pet, at: location))
        let sharedWeightID = UUID()
        let uploadedWeightID = UUID()
        let discardedRecordID = UUID()
        let zone = FamilyOwnedZoneState(
            location: location,
            presentRecordNames: [],
            reportedDeletions: [],
            sharedWeightEntryIDs: [sharedWeightID],
            previous: nil,
            changeToken: Data([1])
        )
        // Uploads that finish between the fetch and the end of applying it.
        try await store.noteUploaded(weightEntryIDs: [uploadedWeightID], for: pet.id)
        try await store.noteDiscarded(recordID: discardedRecordID, for: pet.id)
        try await store.saveZoneCheckpoint(of: zone, for: pet.id)
        let relaunched = try await FamilySharingLocalStore(directory: directory).zoneCheckpoint(for: pet.id)
        XCTAssertEqual(relaunched, FamilyZoneCheckpoint(
            changeToken: Data([1]),
            weightEntryIDs: [sharedWeightID, uploadedWeightID],
            discardedRecordIDs: [discardedRecordID]
        ))
        let next = FamilyOwnedZoneState(
            location: location,
            presentRecordNames: [],
            reportedDeletions: [],
            sharedWeightEntryIDs: [sharedWeightID],
            previous: relaunched,
            changeToken: Data([2])
        )
        XCTAssertFalse(next.isDeleted(.weight, sharedWeightID))
        XCTAssertTrue(next.isDeleted(.weight, uploadedWeightID))
        XCTAssertTrue(next.isDeleted(.record, discardedRecordID))
        XCTAssertFalse(next.isDeleted(.attachment, discardedRecordID))

        try await store.reconcileOwned([:], checkedPetIDs: [pet.id])

        let remainingLocation = try await store.ownedLocation(for: pet.id)
        let remainingChanges = try await store.pendingCount()
        let remainingCheckpoint = try await store.zoneCheckpoint(for: pet.id)
        XCTAssertNil(remainingLocation)
        XCTAssertNil(remainingCheckpoint)
        XCTAssertEqual(remainingChanges, 0)
    }

    func testMissingEntriesNeverReplaceQueuedChangesAndRestoringForgetsDeletions() async throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("ZojiFamilyMissingTests-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = FamilySharingLocalStore(directory: directory)
        let location = FamilyShareLocation(zoneName: "zone", zoneOwnerName: "owner", databaseScope: .ownerPrivate)
        let petID = UUID()
        let deleted = HealthRecord(id: UUID(), petID: petID, kind: .custom, title: "a", occurredAt: Date())
        let absent = HealthRecord(id: UUID(), petID: petID, kind: .custom, title: "b", occurredAt: Date())
        try await store.enqueue(.delete(deleted, at: location))

        try await store.enqueueMissing([
            .save(deleted, replacing: deleted, at: location),
            .save(absent, replacing: absent, at: location),
        ])
        // The record of a completion that is queued, or was dropped as a duplicate.
        let completion = HealthRecord(id: UUID(), petID: petID, kind: .custom, title: "c", occurredAt: Date())
        let duplicate = HealthRecord(id: UUID(), petID: petID, kind: .custom, title: "d", occurredAt: Date())
        let reminder = ReminderItem(id: UUID(), petID: petID, title: "c", kind: .custom, dueAt: Date())
        let completionChange = FamilyPendingChange.complete(
            reminder, replacing: reminder, record: completion, at: location
        )
        try await store.enqueue(completionChange)
        try await store.noteDiscarded(recordID: duplicate.id, for: petID)
        try await store.enqueueMissing([
            .save(completion, replacing: completion, at: location),
            .save(duplicate, replacing: duplicate, at: location),
        ])
        try await store.markCompleted(completionChange.id)
        let queued = try await store.allPendingChanges()
        XCTAssertEqual(queued.map(\.kind), [.deleteHealthRecord, .saveHealthRecord])
        XCTAssertEqual(queued.map(\.entityID), [deleted.id, absent.id])

        // Restoring one record does not bring back what the family deleted.
        let familyDeletedID = UUID()
        try await store.forgetDeletions(ofRestored: [petID: [deleted.id]])
        let remaining = try await store.allPendingChanges()
        XCTAssertEqual(remaining.map(\.entityID), [absent.id])
        func fetch() async throws -> FamilyOwnedZoneState {
            FamilyOwnedZoneState(
                location: location,
                presentRecordNames: [],
                reportedDeletions: ["health_\(deleted.id)", "health_\(familyDeletedID)"],
                sharedWeightEntryIDs: [],
                previous: try await store.zoneCheckpoint(for: petID),
                changeToken: nil
            )
        }
        let zone = try await fetch()
        XCTAssertTrue(zone.isMissing(.record, deleted.id))
        XCTAssertTrue(zone.isDeleted(.record, familyDeletedID))
        // It counts once: deleted again later, it is deleted.
        try await store.saveZoneCheckpoint(of: zone, for: petID)
        let later = try await fetch()
        XCTAssertTrue(later.isDeleted(.record, deleted.id))
    }

    /// Weight `a` was logged while nobody was in the share, so the shared copy
    /// lacks it. Uploading `b` must not make `a` look uploaded.
    func testOnlyWeightsThatReachTheSharedCopyCountAsUploaded() {
        let a = WeightEntry(measuredAt: Date(timeIntervalSince1970: 1_780_000_000), kilograms: 4)
        let b = WeightEntry(measuredAt: Date(timeIntervalSince1970: 1_780_100_000), kilograms: 5)
        let server = Pet(id: UUID(), name: "a", species: .cat)
        var base = server
        base.weightEntries = [a]
        var desired = server
        desired.weightEntries = [a, b]
        let uploaded = FamilySharingService.mergingPetChange(server: server, desired: desired, base: base)
        XCTAssertEqual(uploaded.weightEntries, [b])

        let zone = FamilyOwnedZoneState(
            location: FamilyShareLocation(zoneName: "z", zoneOwnerName: "o", databaseScope: .ownerPrivate),
            presentRecordNames: [], reportedDeletions: [],
            sharedWeightEntryIDs: Set(uploaded.sortedWeightEntries.map(\.id)),
            previous: FamilyZoneCheckpoint(weightEntryIDs: Set(uploaded.sortedWeightEntries.map(\.id))),
            changeToken: nil
        )
        XCTAssertTrue(zone.isMissing(.weight, a.id))
    }

    func testDueDateEditAfterACompletionSurvivesTheMerge() {
        let completedAt = Date(timeIntervalSince1970: 1_780_000_000.7)
        var base = ReminderItem(id: UUID(), petID: UUID(), title: "a", kind: .vaccine, dueAt: completedAt)
        base.lastCompletedAt = completedAt
        var server = base
        server.lastCompletedAt = Date(timeIntervalSince1970: 1_780_000_000)
        var desired = base
        desired.dueAt = completedAt.addingTimeInterval(86_400)
        let merged = FamilySharingService.mergingReminderChange(server: server, desired: desired, base: base)
        XCTAssertEqual(merged.dueAt, desired.dueAt)
    }

    func testSharingAgainStartsFromTheNewerContentAndRemovesNothing() {
        let start = Date(timeIntervalSince1970: 1_780_000_000.4)
        let sharedAt = start.addingTimeInterval(1_000)
        let weight = WeightEntry(measuredAt: start, kilograms: 4)
        let pet = Pet(id: UUID(), name: "old", species: .cat, weightKilograms: 4, weightEntries: [weight])
        func record(_ title: String) -> HealthRecord {
            HealthRecord(id: UUID(), petID: pet.id, kind: .custom, title: title, occurredAt: start)
        }
        let unchanged = record("unchanged")
        let editedHere = record("old")
        let editedThere = record("old")
        let rewritten = record("old")
        let sharedOnly = record("deleted by the owner")
        let reminder = ReminderItem(id: UUID(), petID: pet.id, title: "a", kind: .vaccine, dueAt: start)
        let shared = FamilyPetSharePayload(
            pet: pet,
            records: [unchanged, editedHere, editedThere, rewritten, sharedOnly],
            reminders: [reminder]
        )

        var local = shared
        local.pet.name = "new"
        let newWeight = WeightEntry(measuredAt: start.addingTimeInterval(9_000), kilograms: 5)
        local.pet.weightEntries?.append(newWeight)
        local.records.removeAll { $0.id == sharedOnly.id }
        for index in local.records.indices where local.records[index].id != unchanged.id {
            local.records[index].title = "new"
        }
        local.reminders[0].lastCompletedAt = start.addingTimeInterval(8_000)

        // A refresh wrote everything at 2,000. Since then the owner changed the
        // pet and one record, and a family member changed another.
        let bulk = start.addingTimeInterval(2_000)
        let result = FamilyShareRealignment(
            local: local,
            localDates: [
                pet.id: start.addingTimeInterval(9_000),
                unchanged.id: bulk,
                editedHere.id: start.addingTimeInterval(7_000),
                editedThere.id: bulk.addingTimeInterval(1),
                rewritten.id: bulk.addingTimeInterval(2),
                reminder.id: bulk.addingTimeInterval(3),
            ],
            shared: shared,
            sharedDates: [
                pet.id: sharedAt, unchanged.id: sharedAt, editedHere.id: sharedAt,
                editedThere.id: start.addingTimeInterval(3_000),
                rewritten.id: sharedAt, sharedOnly.id: sharedAt, reminder.id: sharedAt,
            ]
        )

        XCTAssertEqual(result.pet?.name, "new")
        XCTAssertEqual(result.pet?.weightEntries, [weight, newWeight])
        XCTAssertEqual(result.records.map(\.id), [editedHere.id])
        XCTAssertEqual(result.reminders.map(\.id), [reminder.id])
        XCTAssertEqual(result.undecidedCount, 1)
        XCTAssertEqual(result.sharedOnlyCount, 1)
    }

    func testSharingAgainTrustsASingleEditAndMergesCompletionWithIt() {
        let start = Date(timeIntervalSince1970: 1_780_000_000)
        let pet = Pet(id: UUID(), name: "old", species: .cat)
        var renamed = pet
        renamed.name = "new"
        let onlyPet = FamilyShareRealignment(
            local: FamilyPetSharePayload(pet: renamed, records: [], reminders: []),
            localDates: [pet.id: start.addingTimeInterval(100)],
            shared: FamilyPetSharePayload(pet: pet, records: [], reminders: []),
            sharedDates: [pet.id: start]
        )
        XCTAssertEqual(onlyPet.pet?.name, "new")
        XCTAssertEqual(onlyPet.undecidedCount, 0)

        // Completed in the shared copy, then renamed here.
        var here = ReminderItem(id: UUID(), petID: pet.id, title: "a", kind: .vaccine, dueAt: start)
        var there = here
        there.lastCompletedAt = start.addingTimeInterval(50)
        there.dueAt = start.addingTimeInterval(86_400)
        here.title = "b"
        let result = FamilyShareRealignment(
            local: FamilyPetSharePayload(pet: pet, records: [], reminders: [here]),
            localDates: [here.id: start.addingTimeInterval(100)],
            shared: FamilyPetSharePayload(pet: pet, records: [], reminders: [there]),
            sharedDates: [here.id: start.addingTimeInterval(50)]
        )
        XCTAssertNil(result.pet)
        XCTAssertEqual(result.reminders.map(\.title), ["b"])
        XCTAssertEqual(result.reminders.map(\.dueAt), [there.dueAt])
        XCTAssertEqual(result.reminders.map(\.lastCompletedAt), [there.lastCompletedAt])
    }

    func testReplacedPhotosDoNotTakeTheSharedRecordOverTheLimit() {
        let photos = (0 ..< 5).map { HealthRecordAttachment(data: Data([UInt8($0 + 1)])) }
        let shared: [UUID: HealthRecordAttachmentKind] = [photos[0].id: .image]
        XCTAssertEqual(FamilyShareRealignment.fitting(photos, alongside: [:]), photos)
        XCTAssertEqual(FamilyShareRealignment.fitting(photos, alongside: shared), photos)
        let replaced = Dictionary(uniqueKeysWithValues: (0 ..< 5).map { _ in
            (UUID(), HealthRecordAttachmentKind.image)
        })
        XCTAssertEqual(
            FamilyShareRealignment.fitting(photos, alongside: replaced.merging(shared) { $1 }),
            [photos[0]]
        )
    }

    func testSharingAgainKeepsWhatAFamilyMemberChangedLast() {
        let start = Date(timeIntervalSince1970: 1_780_000_000)
        let weight = WeightEntry(measuredAt: start, kilograms: 4)
        let shared = Pet(id: UUID(), name: "a", species: .cat, breed: "by the family")
        var local = Pet(id: shared.id, name: "a", species: .cat, breed: "old")
        local.weightEntries = [weight]
        let result = FamilyShareRealignment(
            local: FamilyPetSharePayload(pet: local, records: [], reminders: []),
            localDates: [local.id: start.addingTimeInterval(100)],
            shared: FamilyPetSharePayload(pet: shared, records: [], reminders: []),
            sharedDates: [shared.id: start],
            familyEditedIDs: [shared.id]
        )
        XCTAssertEqual(result.pet?.breed, "by the family")
        XCTAssertEqual(result.pet?.weightEntries, [weight])
        XCTAssertEqual(result.undecidedCount, 1)
    }

    /// An earlier upload may have reached the server although it is still queued.
    func testChangingAProfileBackSurvivesTheQueue() async throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("ZojiFamilyUndoTests-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = FamilySharingLocalStore(directory: directory)
        let location = FamilyShareLocation(zoneName: "z", zoneOwnerName: "o", databaseScope: .ownerPrivate)
        let first = WeightEntry(measuredAt: Date(timeIntervalSince1970: 1_780_000_000), kilograms: 4)
        let second = WeightEntry(measuredAt: Date(timeIntervalSince1970: 1_780_100_000), kilograms: 5)
        let original = Pet(id: UUID(), name: "a", species: .cat, weightEntries: [first])
        var renamed = original
        renamed.name = "b"
        renamed.weightEntries = [first, second]
        var back = renamed
        back.name = "a"
        try await store.enqueue(.save(renamed, replacing: original, at: location))
        try await store.enqueue(.save(back, replacing: renamed, at: location))

        let queue = try await store.allPendingChanges()
        let change = try XCTUnwrap(queue.first)
        XCTAssertEqual(queue.count, 1)
        for server in [original, renamed] {
            let merged = FamilySharingService.mergingPetChange(
                server: server, desired: try XCTUnwrap(change.pet), base: change.basePet
            )
            XCTAssertEqual(merged.name, "a")
            XCTAssertEqual(merged.weightEntries, [first, second])
        }
    }

    func testCompletionIsFinishedWhateverAnotherDeviceUploadedFirst() {
        let start = Date(timeIntervalSince1970: 1_780_000_000)
        let base = ReminderItem(id: UUID(), petID: UUID(), title: "a", kind: .vaccine, dueAt: start)
        var desired = base
        desired.lastCompletedAt = start.addingTimeInterval(100.6)
        var stored = desired
        stored.lastCompletedAt = start.addingTimeInterval(100)
        var others = base
        others.lastCompletedAt = start.addingTimeInterval(50)
        others.isEnabled = false
        func step(_ server: ReminderItem, _ hasRecord: Bool) -> FamilySharingService.CompletionStep {
            FamilySharingService.completionStep(server: server, base: base, desired: desired, hasRecord: hasRecord)
        }
        XCTAssertEqual(step(base, false), .save(reminder: true, record: true))
        XCTAssertEqual(step(base, true), .save(reminder: true, record: false))
        XCTAssertEqual(step(stored, false), .save(reminder: false, record: true))
        XCTAssertEqual(step(stored, true), .alreadyDone)
        XCTAssertEqual(step(others, false), .completedByOthers)
        XCTAssertEqual(step(others, true), .alreadyDone)
    }

    func testACompletionIsKeptWhenTheOtherOneWasUndoneOrForAnEarlierDay() {
        let calendar = Calendar.current
        let today = calendar.date(bySettingHour: 9, minute: 0, second: 0, of: Date())!
        func day(_ days: Int) -> Date { calendar.date(byAdding: .day, value: days, to: today)! }
        func reminder(due: Int, done: Int?, every days: Int = 1) -> ReminderItem {
            ReminderItem(
                id: id, petID: id, title: "喂食", kind: .feeding, dueAt: day(due), scheduleType: .intervalDays,
                intervalValue: days, advanceDays: [0], lastCompletedAt: done.map(day)
            )
        }
        let id = UUID()
        func step(_ server: ReminderItem, base: ReminderItem) -> FamilySharingService.CompletionStep {
            FamilySharingService.completionStep(
                server: server, base: base,
                desired: ReminderCompletionRule.complete(base, at: today).reminder, hasRecord: false
            )
        }
        // Seen here: done yesterday, due today. Then undone, or moved a day back.
        let seen = reminder(due: 0, done: -1)
        XCTAssertEqual(step(reminder(due: -1, done: nil), base: seen), .completeAgain)
        XCTAssertEqual(step(reminder(due: -1, done: -2), base: seen), .completeAgain)
        // Never seen here: somebody did yesterday's.
        XCTAssertEqual(step(reminder(due: 0, done: -1), base: reminder(due: -1, done: nil)), .completeAgain)
        // Undone before it was due: doing it early still counts.
        XCTAssertEqual(
            step(reminder(due: 3, done: -30, every: 30), base: reminder(due: 29, done: -1, every: 30)), .completeAgain
        )
        // Both did today's: one of them counts.
        var theirs = reminder(due: 1, done: 0)
        theirs.lastCompletedAt = today.addingTimeInterval(-3_600)
        XCTAssertEqual(step(theirs, base: seen), .completedByOthers)
        XCTAssertEqual(
            step(reminder(due: 29, done: -1, every: 30), base: reminder(due: -1, done: nil, every: 30)), .completedByOthers
        )
    }

    /// Undoing it leads back to what the family had, not to what was seen here.
    func testUndoAfterCountingFromTheFamilysVersion() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let now = Date.completionTime(), id = UUID()
        func reminder(due: Double, done: Double?) -> ReminderItem {
            ReminderItem(
                id: id, petID: id, title: "洗澡", kind: .bathGrooming, dueAt: now.addingTimeInterval(due * 86_400),
                scheduleType: .intervalDays, intervalValue: 7, advanceDays: [0],
                lastCompletedAt: done.map { now.addingTimeInterval($0 * 86_400) }
            )
        }
        let seen = reminder(due: 6, done: -1), server = reminder(due: -1, done: nil)
        let here = ReminderCompletionRule.complete(seen, at: now)
        let there = ReminderCompletionRule.complete(server, at: now, recordID: here.record.id).reminder
        let history = ReminderCompletionHistory(directory: directory)
        await history.remember(ReminderCompletionSnapshot(before: seen, completed: here.reminder, record: here.record))
        await history.correct(recordID: here.record.id, before: server, completed: there)
        let snapshot = await history.snapshot(reminderID: id)
        let plan = try XCTUnwrap(ReminderUndoPlan(
            reminder: there, records: [here.record], reminders: [there], snapshot: snapshot
        ))
        XCTAssertEqual(ReminderUndo.restoring(there, completed: plan.completed, before: plan.before), server)

        let location = FamilyShareLocation(zoneName: "z", zoneOwnerName: "o", databaseScope: .shared)
        let queue = FamilySharingLocalStore(directory: directory)
        try await queue.enqueue(.undoCompletion(
            expecting: here.reminder, restoring: seen, deleting: here.record, at: location
        ))
        try await queue.correctChanges(after: FamilyReminderCorrection(before: server, completed: there), at: location)
        let changes = try await queue.allPendingChanges()
        XCTAssertEqual(changes.map(\.reminder), [server])
        XCTAssertEqual(changes.map(\.baseReminder), [there])
        XCTAssertEqual(changes[0].healthRecord?.id, here.record.id)
    }

    func testOwnersPhotosThatNoLongerFitAreLeftOutOfTheUpload() {
        let photos = (0 ..< 11).map {
            HealthRecordAttachment(data: Data([1]), createdAt: Date(timeIntervalSince1970: Double($0)))
        }
        let shared = Array(photos.suffix(8))
        XCTAssertEqual(FamilySharingService.fitting(Array(photos.suffix(9)), afterShared: shared), Array(photos.suffix(9)))
        let fitted = FamilySharingService.fitting(photos, afterShared: shared)
        XCTAssertEqual(fitted.count, 9)
        XCTAssertTrue(shared.allSatisfy(fitted.contains))
    }

    func testMembersEditStaysQueuedWhenTheSharedPetIsGone() {
        func recovery(_ scope: FamilyShareDatabaseScope) -> FamilySyncRecovery? {
            FamilySharingService.syncRecovery(
                for: FamilySharingError.sharedPetNotFound,
                location: FamilyShareLocation(zoneName: "z", zoneOwnerName: "o", databaseScope: scope)
            )
        }
        XCTAssertNotNil(recovery(.ownerPrivate))
        XCTAssertNil(recovery(.shared))
    }

    func testSharingAgainAddsWeightsEvenWhenThePetIsUndecided() {
        let first = WeightEntry(measuredAt: Date(timeIntervalSince1970: 1_780_000_000), kilograms: 4)
        let second = WeightEntry(measuredAt: Date(timeIntervalSince1970: 1_780_100_000), kilograms: 5)
        let shared = Pet(id: UUID(), name: "shared", species: .cat, weightEntries: [first])
        var local = shared
        local.name = "local"
        local.weightEntries = [second]
        let result = FamilyShareRealignment(
            local: FamilyPetSharePayload(pet: local, records: [], reminders: []), localDates: [:],
            shared: FamilyPetSharePayload(pet: shared, records: [], reminders: []), sharedDates: [:]
        )
        XCTAssertEqual(result.pet?.name, "shared")
        XCTAssertEqual(result.pet?.weightEntries, [first, second])
        XCTAssertEqual(result.pet?.weightKilograms, 5)
        XCTAssertEqual(result.undecidedCount, 1)
    }

    /// Discarding the share would drop every queued change of the pet.
    func testPhotoDeletedDuringAnUploadDoesNotEndTheShare() {
        let location = FamilyShareLocation(zoneName: "z", zoneOwnerName: "o", databaseScope: .shared)
        let deleted = FamilySharingService.saveError(for: CKError(.unknownItem))
        XCTAssertEqual((deleted as? CKError)?.code, .serverRecordChanged)
        XCTAssertNil(FamilySharingService.syncRecovery(for: deleted, location: location))
        XCTAssertFalse(FamilySharingService.affectsEveryUpload(deleted))
        let gone = FamilySharingService.saveError(for: CKError(.zoneNotFound))
        XCTAssertEqual(
            FamilySharingService.syncRecovery(for: gone, location: location), .shareUnavailable(location)
        )
    }

    func testFailedBatchReportsTheRecordThatFailed() {
        let batch = CKError(.batchRequestFailed)
        func code(_ failures: [Error]) -> CKError.Code? {
            (FamilySharingService.decisiveFailure(in: failures) as? CKError)?.code
        }
        XCTAssertNil(code([]))
        XCTAssertEqual(code([batch, CKError(.serverRecordChanged), batch]), .serverRecordChanged)
        XCTAssertEqual(code([batch, CKError(.quotaExceeded)]), .quotaExceeded)
        XCTAssertEqual(code([batch]), .batchRequestFailed)
    }

    func testStoredDatesIgnoreFractionsOfASecond() {
        let date = Date(timeIntervalSince1970: 1_780_000_000.7)
        XCTAssertTrue(FamilySharingService.isSameStoredDate(date, Date(timeIntervalSince1970: 1_780_000_000)))
        XCTAssertFalse(FamilySharingService.isSameStoredDate(date, date.addingTimeInterval(60)))
        XCTAssertFalse(FamilySharingService.isSameStoredDate(date, nil))
        XCTAssertTrue(FamilySharingService.isSameStoredDate(nil, nil))
    }

    func testSharedShareReferenceUsesReceivedRootZoneOwner() {
        let staleReference = CKRecord.ID(
            recordName: "share_pet",
            zoneID: CKRecordZone.ID(
                zoneName: "ZojiPet_pet",
                ownerName: "__defaultOwner__"
            )
        )
        let discoveredSharedZone = CKRecordZone.ID(
            zoneName: "ZojiPet_pet",
            ownerName: "_realCloudKitOwner"
        )

        let resolved = FamilySharingService.resolvedShareRecordID(
            referencedShareID: staleReference,
            sharedZoneID: discoveredSharedZone,
            databaseScope: .shared
        )

        XCTAssertEqual(resolved.recordName, staleReference.recordName)
        XCTAssertEqual(resolved.zoneID, discoveredSharedZone)
    }
}
