import Foundation
import OSLog
import SwiftData

protocol PetRepository: Sendable {
    func listPets() async throws -> [Pet]
    func save(_ pet: Pet) async throws
    func delete(petID: UUID) async throws
    func purgeLegacySoftDeletedEntities() async throws
    /// Extra stored copies of entries that share an ID.
    /// When each entry of the pet was last written on any of the user's devices.
    func updateDates(petID: UUID) async throws -> [UUID: Date]
    func duplicateCounts() async throws -> DuplicateCounts
}

protocol HealthRecordRepository: Sendable {
    func listRecords(petID: UUID, includingAttachmentData: Bool) async throws -> [HealthRecord]
    func record(id: UUID) async throws -> HealthRecord?
    func save(_ record: HealthRecord) async throws
    func delete(recordID: UUID) async throws
    func deleteAll(petID: UUID) async throws
    func purgeLegacySoftDeletedEntities() async throws
    /// Extra stored copies of entries that share an ID.
    /// When each entry of the pet was last written on any of the user's devices.
    func updateDates(petID: UUID) async throws -> [UUID: Date]
    func duplicateCounts() async throws -> DuplicateCounts
}

extension HealthRecordRepository {
    /// Timeline and summary screens only need attachment identity and type. The
    /// potentially large external-storage blobs are loaded explicitly by the
    /// detail/editor, backup, and family-sharing paths.
    func listRecords(petID: UUID) async throws -> [HealthRecord] {
        try await listRecords(petID: petID, includingAttachmentData: false)
    }
}

protocol ReminderRepository: Sendable {
    func listReminders(petID: UUID) async throws -> [ReminderItem]
    func save(_ reminder: ReminderItem) async throws
    func delete(reminderID: UUID) async throws
    func deleteAll(petID: UUID) async throws
    func purgeLegacySoftDeletedEntities() async throws
    /// Extra stored copies of entries that share an ID.
    /// When each entry of the pet was last written on any of the user's devices.
    func updateDates(petID: UUID) async throws -> [UUID: Date]
    func duplicateCounts() async throws -> DuplicateCounts
}

extension PetRepository {
    func updateDates(petID: UUID) async throws -> [UUID: Date] { [:] }
    func purgeLegacySoftDeletedEntities() async throws { }
    func duplicateCounts() async throws -> DuplicateCounts { DuplicateCounts() }
}

extension HealthRecordRepository {
    func updateDates(petID: UUID) async throws -> [UUID: Date] { [:] }
    func purgeLegacySoftDeletedEntities() async throws { }
    func duplicateCounts() async throws -> DuplicateCounts { DuplicateCounts() }
}

extension ReminderRepository {
    func updateDates(petID: UUID) async throws -> [UUID: Date] { [:] }
    func purgeLegacySoftDeletedEntities() async throws { }
    func duplicateCounts() async throws -> DuplicateCounts { DuplicateCounts() }
}

/// How many surplus copies the store holds. iCloud and family sharing can each
/// deliver the same entry, and the store has no unique constraint. Only these
/// numbers are kept, on this device, to decide whether cleaning up is worth it.
struct DuplicateCounts: Codable, Equatable, Sendable {
    static let storageKey = "zoji.duplicate-counts.v1"

    var pets = 0
    var records = 0
    var attachments = 0
    var reminders = 0

    static func + (first: Self, second: Self) -> Self {
        Self(
            pets: first.pets + second.pets,
            records: first.records + second.records,
            attachments: first.attachments + second.attachments,
            reminders: first.reminders + second.reminders
        )
    }

    func store(in defaults: UserDefaults = .standard) {
        guard let data = try? JSONEncoder().encode(self) else { return }
        defaults.set(data, forKey: Self.storageKey)
        guard self != DuplicateCounts() else { return }
        Logger(subsystem: "com.haoqianglyu.zoji", category: "Persistence").notice(
            "Duplicate entries: \(pets) pets, \(records) records, \(attachments) attachments, \(reminders) reminders"
        )
    }

    static func surplus(in ids: [UUID]) -> Int {
        ids.count - Set(ids).count
    }
}

private extension Array {
    /// Keeps the most recently updated of the elements that share an ID, in the
    /// order they were fetched.
    func latestByID(_ id: (Element) -> UUID, updatedAt: (Element) -> Date) -> [Element] {
        var latest: [UUID: Int] = [:]
        for (index, element) in enumerated() {
            if let current = latest[id(element)], updatedAt(self[current]) >= updatedAt(element) { continue }
            latest[id(element)] = index
        }
        guard latest.count < count else { return self }
        return latest.values.sorted().map { self[$0] }
    }
}

private extension Date {
    /// The copy just edited has to stay the latest, even when another device
    /// with a fast clock dated its copy in the future.
    static func now(after previous: Date) -> Date {
        max(Date(), previous.addingTimeInterval(0.001))
    }
}

enum PrivateDataScope {
    // Kept only for compatibility with the pre-iCloud local schema. CloudKit's
    // private database already isolates every person's records by Apple Account.
    static let ownerID = UUID(uuidString: "65CA5668-CED8-4D35-A443-327E3E1E6785")!
}

/// T01 uses preview data. T04 will add SwiftData-backed repositories and a pending-change queue.
struct PreviewPetRepository: PetRepository {
    let pets: [Pet]

    func listPets() async throws -> [Pet] { pets }
    func save(_ pet: Pet) async throws { }
    func delete(petID: UUID) async throws { }
}

/// Local-first storage mirrored automatically into the user's private CloudKit database.
@ModelActor
actor SwiftDataPetRepository: PetRepository {
    func listPets() async throws -> [Pet] {
        let descriptor = FetchDescriptor<PetEntity>(
            predicate: #Predicate { entity in
                entity.deletedAt == nil
            },
            sortBy: [SortDescriptor(\PetEntity.createdAt)]
        )

        return try modelContext.fetch(descriptor).latestByID(\.id, updatedAt: \.updatedAt).map { entity in
            let species = PetSpecies(rawValue: entity.speciesRawValue) ?? .other
            return Pet(
                id: entity.id,
                name: entity.name,
                species: species,
                breed: entity.breed,
                avatarSymbol: species.avatarSymbol,
                avatarData: entity.avatarData,
                avatarPresetID: entity.avatarPresetID,
                sex: entity.sexRawValue.flatMap { PetSex(rawValue: $0) },
                birthday: entity.birthday,
                weightKilograms: entity.weightKilograms,
                weightEntries: decodeWeightEntries(entity.weightHistoryData),
                profileStatus: entity.profileStatusRawValue.flatMap(PetProfileStatus.init(rawValue:))
            )
        }
    }

    func save(_ pet: Pet) async throws {
        let petID = pet.id
        let descriptor = FetchDescriptor<PetEntity>(
            predicate: #Predicate { $0.id == petID }
        )

        if let entity = try modelContext.fetch(descriptor).latestByID(\.id, updatedAt: \.updatedAt).first {
            entity.name = pet.name
            entity.speciesRawValue = pet.species.rawValue
            entity.breed = pet.breed
            entity.avatarData = pet.avatarData
            entity.avatarPresetID = pet.avatarPresetID
            entity.sexRawValue = pet.sex?.rawValue
            entity.birthday = pet.birthday
            entity.weightKilograms = pet.weightKilograms
            entity.weightHistoryData = encodeWeightEntries(pet.weightEntries)
            entity.profileStatusRawValue = pet.profileStatus?.rawValue
            entity.updatedAt = .now(after: entity.updatedAt)
            entity.syncStateRawValue = "pending"
        } else {
            let entity = PetEntity(
                id: pet.id,
                ownerID: PrivateDataScope.ownerID,
                name: pet.name,
                species: pet.species
            )
            entity.breed = pet.breed
            entity.avatarData = pet.avatarData
            entity.avatarPresetID = pet.avatarPresetID
            entity.sexRawValue = pet.sex?.rawValue
            entity.birthday = pet.birthday
            entity.weightKilograms = pet.weightKilograms
            entity.weightHistoryData = encodeWeightEntries(pet.weightEntries)
            entity.profileStatusRawValue = pet.profileStatus?.rawValue
            modelContext.insert(entity)
        }

        try modelContext.save()
    }

    func delete(petID: UUID) async throws {
        let descriptor = FetchDescriptor<PetEntity>(
            predicate: #Predicate { $0.id == petID }
        )
        let entities = try modelContext.fetch(descriptor)
        guard !entities.isEmpty else { return }

        // Every copy goes, otherwise an older one would reappear.
        for entity in entities { modelContext.delete(entity) }
        try modelContext.save()
    }

    func purgeLegacySoftDeletedEntities() async throws {
        let descriptor = FetchDescriptor<PetEntity>(
            predicate: #Predicate { $0.deletedAt != nil }
        )
        let entities = try modelContext.fetch(descriptor)
        guard !entities.isEmpty else { return }
        for entity in entities { modelContext.delete(entity) }
        try modelContext.save()
    }

    func updateDates(petID: UUID) async throws -> [UUID: Date] {
        let descriptor = FetchDescriptor<PetEntity>(predicate: #Predicate { $0.id == petID })
        return Dictionary(try modelContext.fetch(descriptor).map { ($0.id, $0.updatedAt) }, uniquingKeysWith: max)
    }

    func duplicateCounts() async throws -> DuplicateCounts {
        var descriptor = FetchDescriptor<PetEntity>()
        descriptor.propertiesToFetch = [\.id]
        let pets = DuplicateCounts.surplus(in: try modelContext.fetch(descriptor).map(\.id))
        return DuplicateCounts(pets: pets)
    }

    private func decodeWeightEntries(_ data: Data?) -> [WeightEntry]? {
        guard let data else { return nil }
        return try? JSONDecoder().decode([WeightEntry].self, from: data)
    }

    private func encodeWeightEntries(_ entries: [WeightEntry]?) -> Data? {
        guard let entries else { return nil }
        return try? JSONEncoder().encode(entries)
    }
}

@ModelActor
actor SwiftDataHealthRecordRepository: HealthRecordRepository {
    func listRecords(
        petID: UUID,
        includingAttachmentData: Bool
    ) async throws -> [HealthRecord] {
        let descriptor = FetchDescriptor<HealthRecordEntity>(
            predicate: #Predicate { entity in
                entity.petID == petID && entity.deletedAt == nil
            },
            sortBy: [SortDescriptor(\HealthRecordEntity.occurredAt, order: .reverse)]
        )

        return try modelContext.fetch(descriptor).latestByID(\.id, updatedAt: \.updatedAt).map { entity in
            try healthRecord(from: entity, includingAttachmentData: includingAttachmentData)
        }
    }

    func record(id: UUID) async throws -> HealthRecord? {
        let descriptor = FetchDescriptor<HealthRecordEntity>(
            predicate: #Predicate { entity in
                entity.id == id && entity.deletedAt == nil
            }
        )
        guard let entity = try modelContext.fetch(descriptor).latestByID(\.id, updatedAt: \.updatedAt).first else { return nil }
        return try healthRecord(from: entity, includingAttachmentData: true)
    }

    func save(_ record: HealthRecord) async throws {
        let recordID = record.id
        let descriptor = FetchDescriptor<HealthRecordEntity>(
            predicate: #Predicate { $0.id == recordID }
        )

        if let entity = try modelContext.fetch(descriptor).latestByID(\.id, updatedAt: \.updatedAt).first {
            entity.kindRawValue = record.kind.rawValue
            entity.title = record.title
            entity.occurredAt = record.occurredAt
            entity.providerName = record.providerName
            entity.costCents = record.costCents
            entity.currencyCode = record.currencyCode
            entity.timeZoneIdentifier = record.timeZoneIdentifier
            entity.notes = record.notes
            entity.caseImageData = nil
            entity.deletedAt = nil
            entity.updatedAt = .now(after: entity.updatedAt)
            entity.syncStateRawValue = "pending"
        } else {
            let entity = HealthRecordEntity(
                id: record.id,
                petID: record.petID,
                kind: record.kind,
                title: record.title,
                occurredAt: record.occurredAt
            )
            entity.providerName = record.providerName
            entity.costCents = record.costCents
            entity.currencyCode = record.currencyCode
            entity.timeZoneIdentifier = record.timeZoneIdentifier
            entity.notes = record.notes
            modelContext.insert(entity)
        }

        try saveAttachments(record.attachments, recordID: record.id)

        try modelContext.save()
    }

    func delete(recordID: UUID) async throws {
        let descriptor = FetchDescriptor<HealthRecordEntity>(
            predicate: #Predicate { $0.id == recordID }
        )
        let entities = try modelContext.fetch(descriptor)
        guard !entities.isEmpty else { return }

        try deleteAttachments(recordID: recordID)
        // Every copy goes, otherwise an older one would reappear.
        for entity in entities { modelContext.delete(entity) }
        try modelContext.save()
    }

    func deleteAll(petID: UUID) async throws {
        let descriptor = FetchDescriptor<HealthRecordEntity>(
            predicate: #Predicate { $0.petID == petID }
        )
        let records = try modelContext.fetch(descriptor)
        guard !records.isEmpty else { return }

        for entity in records {
            try deleteAttachments(recordID: entity.id)
            modelContext.delete(entity)
        }
        try modelContext.save()
    }

    func purgeLegacySoftDeletedEntities() async throws {
        let records = try modelContext.fetch(FetchDescriptor<HealthRecordEntity>())
        let liveRecordIDs = Set(records.lazy.filter { $0.deletedAt == nil }.map(\.id))
        let deletedRecordIDs = Set(records.lazy.filter { $0.deletedAt != nil }.map(\.id))
            .subtracting(liveRecordIDs)
        let attachments = try modelContext.fetch(FetchDescriptor<HealthRecordAttachmentEntity>())
        var hasChanges = false
        // An attachment without its record is kept: iCloud may deliver the record
        // later, and deleting the attachment here would delete it in iCloud too.
        for attachment in attachments
        where attachment.deletedAt != nil || deletedRecordIDs.contains(attachment.recordID) {
            modelContext.delete(attachment)
            hasChanges = true
        }
        for record in records where record.deletedAt != nil {
            modelContext.delete(record)
            hasChanges = true
        }
        if hasChanges { try modelContext.save() }
    }

    func updateDates(petID: UUID) async throws -> [UUID: Date] {
        let descriptor = FetchDescriptor<HealthRecordEntity>(predicate: #Predicate { $0.petID == petID })
        return Dictionary(try modelContext.fetch(descriptor).map { ($0.id, $0.updatedAt) }, uniquingKeysWith: max)
    }

    func duplicateCounts() async throws -> DuplicateCounts {
        var descriptor = FetchDescriptor<HealthRecordEntity>()
        descriptor.propertiesToFetch = [\.id]
        let records = DuplicateCounts.surplus(in: try modelContext.fetch(descriptor).map(\.id))

        var attachmentDescriptor = FetchDescriptor<HealthRecordAttachmentEntity>()
        attachmentDescriptor.propertiesToFetch = [\.id]
        let attachments = DuplicateCounts.surplus(
            in: try modelContext.fetch(attachmentDescriptor).map(\.id)
        )
        return DuplicateCounts(records: records, attachments: attachments)
    }

    private func healthRecord(
        from entity: HealthRecordEntity,
        includingAttachmentData: Bool
    ) throws -> HealthRecord {
        HealthRecord(
            id: entity.id,
            petID: entity.petID,
            kind: RecordKind(rawValue: entity.kindRawValue) ?? .custom,
            title: entity.title,
            occurredAt: entity.occurredAt,
            providerName: entity.providerName,
            costCents: entity.costCents,
            currencyCode: entity.currencyCode,
            timeZoneIdentifier: entity.timeZoneIdentifier,
            notes: entity.notes,
            attachments: try attachments(for: entity, includingData: includingAttachmentData)
        )
    }

    private func attachments(
        for record: HealthRecordEntity,
        includingData: Bool
    ) throws -> [HealthRecordAttachment] {
        let recordID = record.id
        let descriptor = FetchDescriptor<HealthRecordAttachmentEntity>(
            predicate: #Predicate { entity in
                entity.recordID == recordID && entity.deletedAt == nil
            },
            sortBy: [SortDescriptor(\HealthRecordAttachmentEntity.createdAt)]
        )
        let entities = try modelContext.fetch(descriptor).latestByID(\.id, updatedAt: \.updatedAt)
        let storedAttachments = entities.map { entity in
            HealthRecordAttachment(
                id: entity.id,
                kind: entity.kindRawValue.flatMap(HealthRecordAttachmentKind.init(rawValue:)) ?? .image,
                data: includingData ? entity.imageData : Data(),
                originalName: entity.originalName,
                createdAt: entity.createdAt
            )
        }

        // Listed without its data as well. Otherwise nobody knows that saving the
        // record without this photo would delete it.
        if storedAttachments.isEmpty, let legacyImageData = record.caseImageData {
            return [HealthRecordAttachment(
                id: record.id,
                data: includingData ? legacyImageData : Data(),
                createdAt: record.createdAt
            )]
        }
        return storedAttachments
    }

    private func saveAttachments(_ attachments: [HealthRecordAttachment], recordID: UUID) throws {
        let descriptor = FetchDescriptor<HealthRecordAttachmentEntity>(
            predicate: #Predicate { $0.recordID == recordID }
        )
        let existingAttachments = try modelContext.fetch(descriptor)
        let existingByID = Dictionary(
            existingAttachments.map { ($0.id, $0) },
            uniquingKeysWith: { $0.updatedAt >= $1.updatedAt ? $0 : $1 }
        )
        let retainedIDs = Set(attachments.map(\.id))

        for attachment in attachments {
            if let entity = existingByID[attachment.id] {
                entity.imageData = attachment.data
                entity.kindRawValue = attachment.kind.rawValue
                entity.originalName = attachment.originalName
                entity.deletedAt = nil
                entity.updatedAt = .now(after: entity.updatedAt)
                entity.syncStateRawValue = "pending"
            } else {
                modelContext.insert(HealthRecordAttachmentEntity(
                    id: attachment.id,
                    recordID: recordID,
                    kind: attachment.kind,
                    data: attachment.data,
                    originalName: attachment.originalName,
                    createdAt: attachment.createdAt
                ))
            }
        }

        for entity in existingAttachments where !retainedIDs.contains(entity.id) {
            modelContext.delete(entity)
        }
    }

    private func deleteAttachments(recordID: UUID) throws {
        let descriptor = FetchDescriptor<HealthRecordAttachmentEntity>(
            predicate: #Predicate { $0.recordID == recordID }
        )
        for entity in try modelContext.fetch(descriptor) {
            modelContext.delete(entity)
        }
    }
}

@ModelActor
actor SwiftDataReminderRepository: ReminderRepository {
    func listReminders(petID: UUID) async throws -> [ReminderItem] {
        let descriptor = FetchDescriptor<ReminderRuleEntity>(
            predicate: #Predicate { entity in
                entity.deletedAt == nil
            },
            sortBy: [SortDescriptor(\ReminderRuleEntity.dueAt)]
        )

        // A reminder can move to another pet, so an outdated copy may belong to a
        // different one. Compare all copies before choosing this pet's reminders.
        let entities = try modelContext.fetch(descriptor)
            .latestByID(\.id, updatedAt: \.updatedAt)
            .filter { $0.petID == petID }
        return entities.map { entity in
            let kind = RecordKind(rawValue: entity.kindRawValue) ?? .custom
            return ReminderItem(
                id: entity.id,
                petID: entity.petID,
                sourceRecordID: entity.sourceRecordID,
                title: entity.title?.isEmpty == false ? entity.title! : kind.displayName,
                kind: kind,
                dueAt: entity.dueAt,
                scheduleType: ScheduleType(rawValue: entity.scheduleTypeRawValue) ?? .oneOff,
                intervalValue: entity.intervalValue,
                advanceDays: entity.advanceDays,
                isEnabled: entity.enabled,
                lastCompletedAt: entity.lastCompletedAt
            )
        }
    }

    func save(_ reminder: ReminderItem) async throws {
        let reminderID = reminder.id
        let descriptor = FetchDescriptor<ReminderRuleEntity>(
            predicate: #Predicate { $0.id == reminderID }
        )

        let entity: ReminderRuleEntity
        if let storedEntity = try modelContext.fetch(descriptor).latestByID(\.id, updatedAt: \.updatedAt).first {
            entity = storedEntity
        } else {
            entity = ReminderRuleEntity(
                id: reminder.id,
                petID: reminder.petID,
                kind: reminder.kind,
                scheduleType: reminder.scheduleType,
                dueAt: reminder.dueAt
            )
            modelContext.insert(entity)
        }

        entity.petID = reminder.petID
        entity.sourceRecordID = reminder.sourceRecordID
        entity.title = reminder.title
        entity.kindRawValue = reminder.kind.rawValue
        entity.scheduleTypeRawValue = reminder.scheduleType.rawValue
        entity.intervalValue = reminder.intervalValue
        entity.dueAt = reminder.dueAt
        entity.advanceDays = reminder.advanceDays
        entity.enabled = reminder.isEnabled
        entity.lastCompletedAt = reminder.lastCompletedAt
        entity.deletedAt = nil
        entity.updatedAt = .now(after: entity.updatedAt)
        entity.syncStateRawValue = "pending"
        try modelContext.save()
    }

    func delete(reminderID: UUID) async throws {
        let descriptor = FetchDescriptor<ReminderRuleEntity>(
            predicate: #Predicate { $0.id == reminderID }
        )
        let entities = try modelContext.fetch(descriptor)
        guard !entities.isEmpty else { return }

        // Every copy goes, otherwise an older one would reappear.
        for entity in entities { modelContext.delete(entity) }
        try modelContext.save()
    }

    func deleteAll(petID: UUID) async throws {
        // Decided like the list: a reminder belongs to the pet of its latest copy.
        // Its older copies go too, even those that still name another pet.
        let stored = try modelContext.fetch(FetchDescriptor<ReminderRuleEntity>())
        let deletedIDs = Set(
            stored.latestByID(\.id, updatedAt: \.updatedAt).filter { $0.petID == petID }.map(\.id)
        )
        let entities = stored.filter { deletedIDs.contains($0.id) }
        guard !entities.isEmpty else { return }

        for entity in entities {
            modelContext.delete(entity)
        }
        try modelContext.save()
    }

    func purgeLegacySoftDeletedEntities() async throws {
        let descriptor = FetchDescriptor<ReminderRuleEntity>(
            predicate: #Predicate { $0.deletedAt != nil }
        )
        let entities = try modelContext.fetch(descriptor)
        guard !entities.isEmpty else { return }
        for entity in entities { modelContext.delete(entity) }
        try modelContext.save()
    }

    func updateDates(petID: UUID) async throws -> [UUID: Date] {
        let descriptor = FetchDescriptor<ReminderRuleEntity>(predicate: #Predicate { $0.petID == petID })
        return Dictionary(try modelContext.fetch(descriptor).map { ($0.id, $0.updatedAt) }, uniquingKeysWith: max)
    }

    func duplicateCounts() async throws -> DuplicateCounts {
        var descriptor = FetchDescriptor<ReminderRuleEntity>()
        descriptor.propertiesToFetch = [\.id]
        let reminders = DuplicateCounts.surplus(in: try modelContext.fetch(descriptor).map(\.id))
        return DuplicateCounts(reminders: reminders)
    }
}
