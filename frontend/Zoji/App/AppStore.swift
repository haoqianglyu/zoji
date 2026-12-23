import Foundation
import Observation

enum InitialCloudRestore {
    static let storageKey = "zoji.initial-cloud-restore.v1"
    static let retryNotification = Notification.Name("zoji.initial-cloud-restore.retry")

    static var isComplete: Bool { UserDefaults.standard.bool(forKey: storageKey) }
}

enum InitialCloudRestorePhase: Equatable {
    case idle
    case checking(restoredPetCount: Int)
    case restoring(restoredPetCount: Int)
    case delayed(restoredPetCount: Int)

    var isVisible: Bool {
        self != .idle
    }

    var restoredPetCount: Int {
        switch self {
        case .idle:
            0
        case .checking(let count), .restoring(let count), .delayed(let count):
            count
        }
    }
}

@MainActor
@Observable
final class AppStore {
    var selectedPetID: UUID?
    var pets: [Pet]
    var reminders: [ReminderItem] { didSet { remindersVersion += 1 } }
    var records: [HealthRecord] { didSet { recordsVersion += 1 } }
    var hospitals: [HospitalSummary]
    var petPersistenceMessage: String?
    var recordPersistenceMessage: String?
    var reminderPersistenceMessage: String?
    var notificationPermissionMessage: String?
    /// Some alerts are too far away to have a notification yet.
    private(set) var hasUnscheduledAlerts = false
    var initialCloudRestorePhase = InitialCloudRestorePhase.idle
    /// Completions made since launch, known the moment a circle is tapped. The
    /// history on disk has the same a little later.
    private(set) var recentCompletions: [UUID: ReminderCompletionSnapshot] = [:]

    @ObservationIgnored private let petRepository: (any PetRepository)?
    @ObservationIgnored private let healthRecordRepository: (any HealthRecordRepository)?
    @ObservationIgnored private let reminderRepository: (any ReminderRepository)?
    @ObservationIgnored private let notificationScheduler: any ReminderNotificationScheduling
    @ObservationIgnored private let completionHistory: ReminderCompletionHistory
    /// Tell a list that was read from one that has changed while it was read.
    @ObservationIgnored private var remindersVersion = 0
    @ObservationIgnored private var recordsVersion = 0
    @ObservationIgnored private var loadTask: Task<Void, Never>?
    /// Completions, moves and undos show before they are stored. Nothing read
    /// from the database meanwhile may replace what they changed.
    @ObservationIgnored private var writesInProgress = 0
    @ObservationIgnored private var hasReadPets = false
    @ObservationIgnored private var hasReadReminders = false
    @ObservationIgnored private var hasLoadedPersistedPets = false
    @ObservationIgnored private var hasLoadedPersistedRecords = false
    @ObservationIgnored private var hasLoadedPersistedReminders = false
    @ObservationIgnored private var hasPurgedLegacySoftDeletes = false
    @ObservationIgnored private var hasCountedDuplicates = false
    @ObservationIgnored private var familyReloadTask: Task<Void, Never>?
    @ObservationIgnored private var notificationTask: Task<Void, Error>?
    /// Pets shared by family that ring on this device too. They share the
    /// limited number of notifications with the own ones.
    @ObservationIgnored var familyAlerts: @MainActor () -> [FamilyAlertSource] = { [] }
    @ObservationIgnored var snoozes = ReminderSnoozeStore()
    /// Reminders that are being completed, and the records of these completions,
    /// until the completion is queued for the family.
    @ObservationIgnored private var unqueuedCompletionIDs: Set<UUID> = []
    /// Pets, records and reminders being changed here, and when the last change
    /// was queued. A copy of the family's data read before that is older.
    @ObservationIgnored private var changesInProgress: [UUID: Int] = [:]
    @ObservationIgnored private var lastChangedAt: [UUID: ContinuousClock.Instant] = [:]

    init(
        selectedPetID: UUID?,
        pets: [Pet],
        reminders: [ReminderItem],
        records: [HealthRecord],
        hospitals: [HospitalSummary],
        petRepository: (any PetRepository)? = nil,
        healthRecordRepository: (any HealthRecordRepository)? = nil,
        reminderRepository: (any ReminderRepository)? = nil,
        notificationScheduler: any ReminderNotificationScheduling = NoOpReminderNotificationScheduler(),
        completionHistory: ReminderCompletionHistory = .shared
    ) {
        self.selectedPetID = selectedPetID
        self.pets = pets
        self.reminders = reminders
        self.records = records
        self.hospitals = hospitals
        self.petRepository = petRepository
        self.healthRecordRepository = healthRecordRepository
        self.reminderRepository = reminderRepository
        self.notificationScheduler = notificationScheduler
        self.completionHistory = completionHistory
        hasReadPets = !pets.isEmpty
        hasReadReminders = !reminders.isEmpty
    }

    var selectedPet: Pet? {
        pets.first { $0.id == selectedPetID && $0.isActiveProfile }
    }

    var activePets: [Pet] {
        pets.filter(\.isActiveProfile)
    }

    var inactivePets: [Pet] {
        pets.filter { !$0.isActiveProfile }
    }

    func selectedPet(using familyStore: FamilySharingStore) -> SelectedPet? {
        if let sharedPet = familyStore.selectedSharedPet,
           sharedPet.pet.isActiveProfile {
            return .shared(sharedPet)
        }
        guard let selectedPet else {
            // The chosen pet was archived or left; never hide the others.
            return selectablePets(using: familyStore).first
        }
        return localSelection(for: selectedPet)
    }

    func selectablePets(using familyStore: FamilySharingStore) -> [SelectedPet] {
        activePets.map { localSelection(for: $0) }
            + familyStore.sharedPets.filter { $0.pet.isActiveProfile }.map { .shared($0) }
    }

    func select(_ selection: SelectedPet, using familyStore: FamilySharingStore) {
        switch selection {
        case .local(let pet, _, _):
            selectedPetID = pet.id
            familyStore.selectPrivatePet()
        case .shared(let sharedPet):
            familyStore.selectedSharedPetID = sharedPet.id
        }
    }

    func recentCompletions(with familyStore: FamilySharingStore) -> [UUID: ReminderCompletionSnapshot] {
        familyStore.recentCompletions.merging(recentCompletions) { _, own in own }
    }

    private func localSelection(for pet: Pet) -> SelectedPet {
        .local(
            pet: pet,
            records: records.filter { $0.petID == pet.id },
            reminders: reminders.filter { $0.petID == pet.id }
        )
    }

    func rescheduleNotificationsForCurrentLanguage() async {
        try? await rescheduleNotifications()
    }

    /// Before pets and reminders have been read once, a plan would be empty and
    /// remove what is already scheduled.
    var canPlanNotifications: Bool {
        (petRepository == nil || hasReadPets) && (reminderRepository == nil || hasReadReminders)
    }

    /// Plans the notifications of all reminders again. Every change can move the
    /// limited number of slots to other reminders, so there is no partial update.
    private func rescheduleNotifications() async throws {
        guard canPlanNotifications else { return }
        // One at a time, each planned from the data at its start, so that the
        // last change always wins.
        let previous = notificationTask
        let task = Task { @MainActor [weak self] in
            _ = await previous?.result
            guard let self else { return }
            let petNames = Dictionary(self.activePets.map { ($0.id, $0.name) }, uniquingKeysWith: { $1 })
            let plan = ReminderNotificationPlanner.plan(
                for: self.reminders,
                petNames: petNames,
                family: self.familyAlerts(),
                snoozes: self.snoozes.upcoming()
            )
            self.hasUnscheduledAlerts = plan.leavesOutAlerts
            try await self.notificationScheduler.replaceAllNotifications(with: plan.notifications)
        }
        notificationTask = task
        try await task.value
    }

    func makeBackupArchive() async throws -> ZojiBackupArchive {
        var completeRecords: [HealthRecord] = []
        for pet in pets {
            completeRecords.append(contentsOf: try await recordsWithAttachmentData(petID: pet.id))
        }
        return ZojiBackupArchive(
            selectedPetID: selectedPetID,
            pets: pets,
            records: completeRecords,
            reminders: reminders
        )
    }

    func healthRecordWithAttachments(id: UUID) async throws -> HealthRecord? {
        if let healthRecordRepository {
            return try await healthRecordRepository.record(id: id)
        }
        return records.first { $0.id == id }
    }

    /// Read from the store, which iCloud may have updated since the last reload.
    func familySharePayload(for pet: Pet) async throws -> FamilyPetSharePayload {
        FamilyPetSharePayload(
            pet: try await petRepository?.listPets().first { $0.id == pet.id } ?? pet,
            records: try await recordsWithAttachmentData(petID: pet.id),
            reminders: try await reminderRepository?.listReminders(petID: pet.id) ?? reminders
        )
    }

    /// `nil` until the first iCloud restore is complete, because this device may
    /// not have the latest content yet.
    func localUpdateDates(petID: UUID) async throws -> [UUID: Date]? {
        guard InitialCloudRestore.isComplete, let petRepository, let healthRecordRepository, let reminderRepository
        else { return nil }
        return try await petRepository.updateDates(petID: petID)
            .merging(healthRecordRepository.updateDates(petID: petID)) { $1 }
            .merging(reminderRepository.updateDates(petID: petID)) { $1 }
    }

    /// The device that completed the reminder uploads the record together with
    /// the reminder. If this one uploaded the record first, version 1.0.3 would
    /// take the completion for done and leave the reminder uncompleted.
    private static func isRecentCompletion(_ record: HealthRecord) -> Bool {
        record.notes == HealthRecord.reminderCompletionNoteMarker
            && record.occurredAt > Date().addingTimeInterval(-7 * 86_400)
    }

    /// Refreshing needs only the pets. Reading all attachments of every pet
    /// here made each launch slower with every photo.
    func refreshFamily(_ familyStore: FamilySharingStore) async {
        await familyStore.refresh(privatePets: pets) { [weak self] pet in
            guard let self else { throw CancellationError() }
            return try await self.familySharePayload(for: pet)
        }
    }

    func importBackupArchive(_ archive: ZojiBackupArchive) async throws {
        ReviewPromptCenter.shared.clear()
        try archive.validate()
        await familyReloadTask?.value
        let restoredIDs = Dictionary(archive.pets.map { pet in
            let records = archive.records.filter { $0.petID == pet.id }
            return (pet.id, Set(
                pet.sortedWeightEntries.map(\.id)
                    + records.map(\.id)
                    + records.flatMap { $0.attachments.map(\.id) }
                    + archive.reminders.filter { $0.petID == pet.id }.map(\.id)
            ))
        }, uniquingKeysWith: { $0.union($1) })
        try? await FamilySharingLocalStore.shared.forgetDeletions(ofRestored: restoredIDs)

        for pet in archive.pets {
            try await petRepository?.save(pet)
        }
        for record in archive.records {
            try await healthRecordRepository?.save(record)
        }
        for reminder in archive.reminders {
            try await reminderRepository?.save(reminder)
        }

        await reloadPersistedData()
        if let selectedPetID = archive.selectedPetID,
           pets.contains(where: { $0.id == selectedPetID }) {
            self.selectedPetID = selectedPetID
        }
    }

    private func beginChange(_ ids: [UUID]) {
        for id in ids { changesInProgress[id, default: 0] += 1 }
    }

    private func endChange(_ ids: [UUID]) {
        for id in ids {
            lastChangedAt[id] = .now
            changesInProgress[id] = changesInProgress[id].flatMap { $0 > 1 ? $0 - 1 : nil }
        }
    }

    private func wasChangedHere(_ id: UUID, since date: ContinuousClock.Instant) -> Bool {
        changesInProgress[id] != nil || lastChangedAt[id].map { $0 >= date } == true
    }

    /// Brings the owner's local-first SwiftData mirror up to date with what
    /// family members edited in the owner's shared CloudKit zone.
    ///
    /// The shared copy can be older than this device, so an entry it lacks is
    /// kept here and reported as missing. Only entries that CloudKit reports as
    /// deleted are deleted.
    ///
    /// What is changed on this device while this runs, such as a reminder being
    /// ticked off, stays as it is. The next refresh has it in both copies.
    ///
    /// - Parameter fetchedAt: when reading the shared copy began.
    /// - Returns: what the shared copy lacks, or `nil` when nothing was applied
    ///   because iCloud may still be restoring this device's own data.
    @discardableResult
    func applyOwnedFamilyPayload(
        _ payload: FamilyPetSharePayload,
        zone: FamilyOwnedZoneState,
        fetchedAt: ContinuousClock.Instant = .now,
        isRestoreComplete: Bool = InitialCloudRestore.isComplete
    ) async throws -> FamilyMissingEntries? {
        guard isRestoreComplete else { return nil }
        try payload.validate()
        let petID = payload.pet.id
        // Read from the store: iCloud may have delivered entries since the last
        // reload, and saving a record drops attachments it is not given.
        let localPet = try await petRepository?.listPets().first { $0.id == petID }
            ?? pets.first { $0.id == petID }
        let localRecords = try await healthRecordRepository?.listRecords(petID: petID)
            ?? records.filter { $0.petID == petID }
        let localReminders = try await reminderRepository?.listReminders(petID: petID)
            ?? reminders.filter { $0.petID == petID }
        var missing = FamilyMissingEntries()

        var pet = payload.pet
        let sharedWeightIDs = Set(pet.sortedWeightEntries.map(\.id))
        let localWeights = localPet?.sortedWeightEntries ?? []
        let keptWeights = localWeights.filter {
            !sharedWeightIDs.contains($0.id) && !zone.isDeleted(.weight, $0.id)
        }
        if !keptWeights.isEmpty {
            pet.weightEntries = (pet.sortedWeightEntries + keptWeights).sorted { $0.measuredAt < $1.measuredAt }
            pet.weightKilograms = pet.sortedWeightEntries.last?.kilograms
            missing.weightIDs = Set(keptWeights.map(\.id))
        }

        var sharedRecords = payload.records
        var deletedRecordIDs = Set<UUID>()
        for local in localRecords {
            guard let index = sharedRecords.firstIndex(where: { $0.id == local.id }) else {
                if zone.isDeleted(.record, local.id) {
                    deletedRecordIDs.insert(local.id)
                } else if zone.isMissing(.record, local.id) {
                    missing.recordIDs.insert(local.id)
                }
                continue
            }
            let shared = sharedRecords[index]
            let keptIDs = Set(local.attachments.map(\.id))
                .subtracting(shared.attachments.map(\.id))
                .filter { !zone.isDeleted(.attachment, $0) }
            guard !keptIDs.isEmpty, let complete = try await healthRecordWithAttachments(id: local.id) else { continue }
            sharedRecords[index].attachments = (
                shared.attachments + complete.attachments.filter { keptIDs.contains($0.id) }
            ).sorted { $0.createdAt < $1.createdAt }
            let missingIDs = keptIDs.filter { zone.isMissing(.attachment, $0) }
            if !missingIDs.isEmpty { missing.attachmentIDs[local.id] = missingIDs }
        }

        let sharedReminderIDs = Set(payload.reminders.map(\.id))
        var deletedReminderIDs = Set<UUID>()
        for local in localReminders where !sharedReminderIDs.contains(local.id) {
            if zone.isDeleted(.reminder, local.id) {
                deletedReminderIDs.insert(local.id)
            } else if zone.isMissing(.reminder, local.id) {
                missing.reminderIDs.insert(local.id)
            }
        }

        // Deleted here in the meantime.
        if wasChangedHere(petID, since: fetchedAt), !pets.contains(where: { $0.id == petID }) { return nil }
        if wasChangedHere(petID, since: fetchedAt) {
            missing.weightIDs = []
        } else {
            try await petRepository?.save(pet)
        }
        if !wasChangedHere(petID, since: fetchedAt) {
            if let index = pets.firstIndex(where: { $0.id == petID }) {
                pets[index] = pet
            } else {
                pets.append(pet)
            }
        }

        for recordID in deletedRecordIDs {
            try await healthRecordRepository?.delete(recordID: recordID)
        }
        for record in sharedRecords where !wasChangedHere(record.id, since: fetchedAt) {
            try await healthRecordRepository?.save(record)
        }

        for reminderID in deletedReminderIDs {
            try await reminderRepository?.delete(reminderID: reminderID)
        }
        for reminder in payload.reminders where !wasChangedHere(reminder.id, since: fetchedAt) {
            try await reminderRepository?.save(reminder)
        }

        // Again, because something may have been changed during the saving.
        missing.leftSomethingOut = ([petID] + sharedRecords.map(\.id) + payload.reminders.map(\.id))
            .contains { wasChangedHere($0, since: fetchedAt) }
        sharedRecords.removeAll { wasChangedHere($0.id, since: fetchedAt) }
        let sharedReminders = payload.reminders.filter { !wasChangedHere($0.id, since: fetchedAt) }
        let replacedRecordIDs = deletedRecordIDs.union(sharedRecords.map(\.id))
        records.removeAll { replacedRecordIDs.contains($0.id) }
        records.append(contentsOf: sharedRecords.map(Self.withoutAttachmentData))
        let replacedReminderIDs = deletedReminderIDs.union(sharedReminders.map(\.id))
        reminders.removeAll { replacedReminderIDs.contains($0.id) }
        reminders.append(contentsOf: sharedReminders)
        await scheduleNotifications(requestingAuthorization: false)
        return missing
    }

    /// Changes that add the missing entries to the shared copy. They are built
    /// from what is stored now, because the owner may have edited or deleted an
    /// entry in the meantime. Each change is based on the entry itself, so if
    /// the shared copy has it after all, the family's version stays.
    func changesUploading(
        _ missing: FamilyMissingEntries,
        petID: UUID,
        to location: FamilyShareLocation
    ) async throws -> [FamilyPendingChange] {
        var changes: [FamilyPendingChange] = []
        if !missing.weightIDs.isEmpty,
           let pet = try await petRepository?.listPets().first(where: { $0.id == petID }) {
            var base = pet
            base.weightEntries?.removeAll { missing.weightIDs.contains($0.id) }
            if base != pet { changes.append(.save(pet, replacing: base, at: location)) }
        }
        for id in missing.recordIDs.union(missing.attachmentIDs.keys)
        where !unqueuedCompletionIDs.contains(id) {
            // One above the attachment limit cannot be uploaded and stays here only.
            guard let record = try await healthRecordRepository?.record(id: id),
                  (try? HealthRecordAttachmentPolicy.validate(record.attachments)) != nil,
                  !missing.recordIDs.contains(id) || !Self.isRecentCompletion(record) else { continue }
            var base = record
            if let attachmentIDs = missing.attachmentIDs[id] {
                base.attachments.removeAll { attachmentIDs.contains($0.id) }
                guard base != record else { continue }
            }
            changes.append(.save(record, replacing: base, at: location))
        }
        if !missing.reminderIDs.isEmpty {
            let stored = try await reminderRepository?.listReminders(petID: petID) ?? []
            for reminder in stored
            where missing.reminderIDs.contains(reminder.id) && !unqueuedCompletionIDs.contains(reminder.id) {
                changes.append(.save(reminder, replacing: reminder, at: location))
            }
        }
        return changes
    }

    func reloadPersistedData() async {
        await load { store in
            await store.purgeLegacySoftDeletesIfNeeded()
            store.hasLoadedPersistedPets = false
            store.hasLoadedPersistedRecords = false
            store.hasLoadedPersistedReminders = false
        }
        await countDuplicatesIfNeeded()
    }

    /// Two loads never overlap: the app coming to the front and a notification
    /// button can ask for the same data at the same moment.
    private func load(preparing prepare: @escaping @MainActor (AppStore) async -> Void = { _ in }) async {
        let previous = loadTask
        let task = Task { @MainActor in
            await previous?.value
            await prepare(self)
            await loadPersistedPetsIfNeeded()
            await loadPersistedRecordsIfNeeded()
            await loadPersistedRemindersIfNeeded()
        }
        loadTask = task
        await task.value
        if hasLoadedEverything, !isLoaded { isLoaded = true }
    }

    private func countDuplicatesIfNeeded() async {
        guard !hasCountedDuplicates, let petRepository, let healthRecordRepository, let reminderRepository,
              let pets = try? await petRepository.duplicateCounts(),
              let records = try? await healthRecordRepository.duplicateCounts(),
              let reminders = try? await reminderRepository.duplicateCounts() else { return }
        hasCountedDuplicates = true
        (pets + records + reminders).store()
    }

    private func purgeLegacySoftDeletesIfNeeded() async {
        guard !hasPurgedLegacySoftDeletes else { return }
        do {
            try await healthRecordRepository?.purgeLegacySoftDeletedEntities()
            try await reminderRepository?.purgeLegacySoftDeletedEntities()
            try await petRepository?.purgeLegacySoftDeletedEntities()
            hasPurgedLegacySoftDeletes = true
        } catch {
            recordPersistenceMessage = String(localized: "清理旧版已删除数据失败：\(error.localizedDescription)", locale: L10n.locale)
        }
    }

    /// Reloads the local SwiftData mirror and reconciles both directions of
    /// family sharing. App launch, foreground refresh, and the Home pull gesture
    /// use this same path so they cannot drift into different sync behavior.
    func reloadPersistedAndFamilyData(using familyStore: FamilySharingStore) async {
        if let familyReloadTask {
            await familyReloadTask.value
            return
        }
        let task = Task { @MainActor [weak self, weak familyStore] in
            guard let self, let familyStore else { return }
            await self.performPersistedAndFamilyReload(using: familyStore)
        }
        familyReloadTask = task
        await task.value
        familyReloadTask = nil
    }

    private func performPersistedAndFamilyReload(using familyStore: FamilySharingStore) async {
        await reloadPersistedData()
        familyStore.resolveLaunchSelection(hasPrivatePets: !activePets.isEmpty)
        // The App Store fixture already contains a deterministic family snapshot.
        // Never reconcile that empty screenshot payload back into the in-memory
        // private records, otherwise launch refresh would erase demo timelines.
        guard !PersistenceController.isMarketingDemo else { return }
        guard PersistenceController.isCloudKitConfigured else { return }

        await refreshFamily(familyStore)

        for (payload, zone, fetchedAt) in familyStore.takeFetchedOwnedPets() {
            do {
                let petID = payload.pet.id
                guard let missing = try await applyOwnedFamilyPayload(
                    payload, zone: zone, fetchedAt: fetchedAt
                ) else { continue }
                // Only now, so that a failure above applies the deletions again.
                try await FamilySharingLocalStore.shared.saveZoneCheckpoint(
                    of: zone, for: petID, leftSomethingOut: missing.leftSomethingOut
                )
                guard zone.isMigrated else { continue }
                let changes = try await changesUploading(missing, petID: petID, to: zone.location)
                try await FamilySharingLocalStore.shared.enqueueMissing(changes)
                if !changes.isEmpty {
                    NotificationCenter.default.post(
                        name: FamilySharingService.pendingChangesDidUpdateNotification,
                        object: nil
                    )
                }
            } catch {
                recordPersistenceMessage = String(localized: "家庭共享数据已读取，但暂时无法更新本机副本：\(error.localizedDescription)", locale: L10n.locale)
            }
        }
    }

    var hasLoadedEverything: Bool {
        hasLoadedPersistedPets && hasLoadedPersistedRecords && hasLoadedPersistedReminders
    }

    /// The same, for views that wait for it.
    private(set) var isLoaded = false

    /// Reads what is on this device, without the network, for work done while
    /// the app is not on screen.
    func loadForBackgroundWork() async {
        guard !hasLoadedEverything || loadTask != nil else { return }
        await load()
    }

    /// Waits until everything shown has been stored or taken back.
    func finishWrites() async {
        while writesInProgress > 0 { try? await Task.sleep(for: .milliseconds(10)) }
    }

    func loadPersistedPetsIfNeeded() async {
        guard !hasLoadedPersistedPets, let petRepository else { return }

        do {
            pets = try await petRepository.listPets()
            if !pets.contains(where: { $0.id == selectedPetID && $0.isActiveProfile }) {
                selectedPetID = activePets.first?.id
            }
            hasLoadedPersistedPets = true
            hasReadPets = true
        } catch {
            petPersistenceMessage = L10n.string("读取宠物资料失败，请重新打开 App 后再试。")
        }
    }

    /// Otherwise nothing would be read and count as everything.
    private var hasPetsToReadFor: Bool { petRepository == nil || hasLoadedPersistedPets }

    func loadPersistedRecordsIfNeeded() async {
        guard !hasLoadedPersistedRecords, hasPetsToReadFor, let healthRecordRepository else { return }

        do {
            var persistedRecords: [HealthRecord] = []
            var version: Int
            repeat {
                await finishWrites()
                version = recordsVersion
                persistedRecords = []
                for pet in pets {
                    persistedRecords.append(contentsOf: try await healthRecordRepository.listRecords(petID: pet.id))
                }
            } while version != recordsVersion || writesInProgress > 0
            records = persistedRecords
            hasLoadedPersistedRecords = true
        } catch {
            recordPersistenceMessage = L10n.string("读取健康记录失败，请稍后重试。")
        }
    }

    func loadPersistedRemindersIfNeeded() async {
        guard !hasLoadedPersistedReminders, hasPetsToReadFor, let reminderRepository else { return }

        do {
            var persistedReminders: [ReminderItem] = []
            var version: Int
            repeat {
                // A completion saved while this was reading must not be undone
                // by the older list.
                await finishWrites()
                version = remindersVersion
                persistedReminders = []
                for pet in pets {
                    persistedReminders.append(contentsOf: try await reminderRepository.listReminders(petID: pet.id))
                }
            } while version != remindersVersion || writesInProgress > 0
            reminders = persistedReminders
            hasLoadedPersistedReminders = true
            hasReadReminders = true
            try? await rescheduleNotifications()
        } catch {
            reminderPersistenceMessage = L10n.string("读取提醒失败，请稍后重试。")
        }
    }

    func addPet(
        name: String,
        species: PetSpecies,
        breed: String?,
        sex: PetSex?,
        birthday: Date?,
        weightKilograms: Double?,
        avatarData: Data? = nil,
        avatarPresetID: String? = nil
    ) async throws {
        let initialWeightEntries = weightKilograms.map {
            [WeightEntry(measuredAt: Date(), kilograms: $0)]
        }
        let pet = try validatedPet(
            id: UUID(),
            name: name,
            species: species,
            breed: breed,
            sex: sex,
            birthday: birthday,
            weightKilograms: weightKilograms,
            weightEntries: initialWeightEntries,
            avatarData: avatarData,
            avatarPresetID: avatarPresetID
        )

        try await petRepository?.save(pet)
        pets.append(pet)
        selectedPetID = pet.id
    }

    func updatePet(
        id: UUID,
        name: String,
        species: PetSpecies,
        breed: String?,
        sex: PetSex?,
        birthday: Date?,
        weightKilograms: Double?,
        avatarData: Data? = nil,
        avatarPresetID: String? = nil
    ) async throws {
        let changedIDs = [id]
        beginChange(changedIDs)
        defer { endChange(changedIDs) }
        guard let index = pets.firstIndex(where: { $0.id == id }) else { return }
        let originalPet = pets[index]
        var weightEntries = originalPet.weightEntries ?? []
        if let weightKilograms,
           originalPet.weightKilograms.map({
               !RegionalFormat.representsSameDisplayedMass($0, weightKilograms, species: species)
           }) ?? true {
            weightEntries.append(WeightEntry(measuredAt: Date(), kilograms: weightKilograms))
        }
        let resolvedWeight = weightKilograms ?? weightEntries.max(by: { $0.measuredAt < $1.measuredAt })?.kilograms
        let pet = try validatedPet(
            id: id,
            name: name,
            species: species,
            breed: breed,
            sex: sex,
            birthday: birthday,
            weightKilograms: resolvedWeight,
            weightEntries: weightEntries,
            avatarData: avatarData,
            avatarPresetID: avatarPresetID,
            profileStatus: originalPet.profileStatus
        )

        try await petRepository?.save(pet)
        replaceListed(pet)
        if let location = await FamilySharingService.shared.ownedMutationLocation(for: id) {
            try? await FamilySharingLocalStore.shared.upsertCachedOwnedPet(pet, location: location)
            await enqueueFamilyChange(.save(pet, replacing: originalPet, at: location))
        }
    }

    func setPetProfileStatus(id: UUID, status: PetProfileStatus) async throws {
        let changedIDs = [id]
        beginChange(changedIDs)
        defer { endChange(changedIDs) }
        ReviewPromptCenter.shared.clear()
        guard let index = pets.firstIndex(where: { $0.id == id }) else {
            throw WeightEntryValidationError.petNotFound
        }
        let originalPet = pets[index]
        var pet = originalPet
        pet.profileStatus = status == .active ? nil : status

        try await petRepository?.save(pet)
        replaceListed(pet)

        if !status.isActive, selectedPetID == id {
            selectedPetID = activePets.first?.id
        }
        await scheduleNotifications(requestingAuthorization: false)

        if let location = await FamilySharingService.shared.ownedMutationLocation(for: id) {
            try? await FamilySharingLocalStore.shared.upsertCachedOwnedPet(pet, location: location)
            await enqueueFamilyChange(.save(pet, replacing: originalPet, at: location))
        }
    }

    func addWeightEntry(petID: UUID, kilograms: Double, measuredAt: Date) async throws {
        guard let index = pets.firstIndex(where: { $0.id == petID }) else {
            throw WeightEntryValidationError.petNotFound
        }
        try validateWeightEntry(kilograms: kilograms, measuredAt: measuredAt)

        let originalPet = pets[index]
        var pet = originalPet
        var entries = pet.weightEntries ?? []
        entries.append(WeightEntry(measuredAt: measuredAt, kilograms: kilograms))
        pet.weightEntries = entries.sorted { $0.measuredAt < $1.measuredAt }
        pet.weightKilograms = pet.sortedWeightEntries.last?.kilograms
        try await persistUpdatedPet(pet, replacing: originalPet)
    }

    func updateWeightEntry(
        petID: UUID,
        entryID: UUID,
        kilograms: Double,
        measuredAt: Date
    ) async throws {
        guard let index = pets.firstIndex(where: { $0.id == petID }) else {
            throw WeightEntryValidationError.petNotFound
        }
        try validateWeightEntry(kilograms: kilograms, measuredAt: measuredAt)

        let originalPet = pets[index]
        var pet = originalPet
        guard var entries = pet.weightEntries,
              let entryIndex = entries.firstIndex(where: { $0.id == entryID }) else {
            throw WeightEntryValidationError.entryNotFound
        }
        entries[entryIndex].kilograms = kilograms
        entries[entryIndex].measuredAt = measuredAt
        pet.weightEntries = entries.sorted { $0.measuredAt < $1.measuredAt }
        pet.weightKilograms = pet.sortedWeightEntries.last?.kilograms
        try await persistUpdatedPet(pet, replacing: originalPet)
    }

    func deleteWeightEntry(petID: UUID, entryID: UUID) async throws {
        guard let index = pets.firstIndex(where: { $0.id == petID }) else {
            throw WeightEntryValidationError.petNotFound
        }
        let originalPet = pets[index]
        var pet = originalPet
        pet.weightEntries?.removeAll { $0.id == entryID }
        pet.weightKilograms = pet.sortedWeightEntries.last?.kilograms
        try await persistUpdatedPet(pet, replacing: originalPet)
    }

    func deletePet(id: UUID) async throws {
        let changedIDs = [id]
        beginChange(changedIDs)
        defer { endChange(changedIDs) }
        let deletedPet = pets.first { $0.id == id }
        let familyLocation: FamilyShareLocation? = if deletedPet != nil {
            await FamilySharingService.shared.ownedMutationLocation(for: id)
        } else { nil }
        let deletionChange: FamilyPendingChange? = if let deletedPet, let familyLocation {
            FamilyPendingChange.delete(deletedPet, at: familyLocation)
        } else { nil }

        // A shared pet loses its last owner-side UI entry after deletion. Store
        // the CloudKit deletion in the durable outbox before removing that entry,
        // otherwise an outbox write failure would leave an unreachable zombie
        // share in every family member's app.
        if let deletionChange {
            try await FamilySharingLocalStore.shared.enqueue(deletionChange)
        }
        do {
            try await reminderRepository?.deleteAll(petID: id)
            try await healthRecordRepository?.deleteAll(petID: id)
            try await petRepository?.delete(petID: id)
        } catch {
            if let deletionChange {
                try? await FamilySharingLocalStore.shared.markCompleted(deletionChange.id)
            }
            throw error
        }
        await completionHistory.forget(petID: id)
        pets.removeAll { $0.id == id }
        reminders.removeAll { $0.petID == id }
        records.removeAll { $0.petID == id }
        if selectedPetID == id {
            selectedPetID = pets.first?.id
        }
        try? await rescheduleNotifications()
        if deletionChange != nil {
            NotificationCenter.default.post(
                name: FamilySharingService.pendingChangesDidUpdateNotification,
                object: nil
            )
        }
    }

    @discardableResult
    func addHealthRecord(
        petID: UUID,
        kind: RecordKind,
        title: String,
        occurredAt: Date,
        providerName: String?,
        costCents: Int?,
        currencyCode: String? = nil,
        notes: String? = nil,
        attachments: [HealthRecordAttachment] = []
    ) async throws -> HealthRecord {
        let record = try validatedHealthRecord(
            id: UUID(),
            petID: petID,
            kind: kind,
            title: title,
            occurredAt: occurredAt,
            providerName: providerName,
            costCents: costCents,
            currencyCode: currencyCode,
            notes: notes,
            attachments: attachments
        )

        try await healthRecordRepository?.save(record)
        records.append(Self.withoutAttachmentData(record))
        selectedPetID = petID
        if let location = await FamilySharingService.shared.ownedMutationLocation(for: petID) {
            await enqueueFamilyChange(.save(record, at: location))
        }
        return record
    }

    func updateHealthRecord(
        id: UUID,
        kind: RecordKind,
        title: String,
        occurredAt: Date,
        providerName: String?,
        costCents: Int?,
        currencyCode: String? = nil,
        notes: String? = nil,
        attachments: [HealthRecordAttachment] = []
    ) async throws {
        let changedIDs = [id]
        beginChange(changedIDs)
        defer { endChange(changedIDs) }
        guard let entry = records.first(where: { $0.id == id }) else { return }
        let originalRecord = try await healthRecordRepository?.record(id: id) ?? entry
        let record = try validatedHealthRecord(
            id: id,
            petID: originalRecord.petID,
            kind: kind,
            title: title,
            occurredAt: occurredAt,
            providerName: providerName,
            costCents: costCents,
            currencyCode: currencyCode,
            timeZoneIdentifier: originalRecord.timeZone(afterMovingTo: occurredAt),
            notes: notes,
            attachments: attachments
        )

        try await healthRecordRepository?.save(record)
        // The list may have changed while the record was read and saved.
        if let index = records.firstIndex(where: { $0.id == id }) {
            records[index] = Self.withoutAttachmentData(record)
        }
        if let location = await FamilySharingService.shared.ownedMutationLocation(for: record.petID) {
            await enqueueFamilyChange(.save(record, replacing: originalRecord, at: location))
        }
    }

    func deleteHealthRecord(id: UUID) async throws {
        let changedIDs = [id] + reminders.filter { $0.sourceRecordID == id }.map(\.id)
        beginChange(changedIDs)
        defer { endChange(changedIDs) }
        let deletedRecord = records.first { $0.id == id }
        let linkedReminders = reminders.filter { $0.sourceRecordID == id }
        let familyLocation: FamilyShareLocation? = if let deletedRecord {
            await FamilySharingService.shared.ownedMutationLocation(for: deletedRecord.petID)
        } else { nil }
        for reminder in linkedReminders {
            try await reminderRepository?.delete(reminderID: reminder.id)
        }
        try await healthRecordRepository?.delete(recordID: id)
        reminders.removeAll { $0.sourceRecordID == id }
        records.removeAll { $0.id == id }
        if !linkedReminders.isEmpty { try? await rescheduleNotifications() }
        if let deletedRecord, let familyLocation {
            await enqueueFamilyChange(.delete(deletedRecord, at: familyLocation))
            for reminder in linkedReminders {
                await enqueueFamilyChange(.delete(reminder, at: familyLocation))
            }
        }
    }

    func addReminder(
        petID: UUID,
        sourceRecordID: UUID? = nil,
        title: String,
        kind: RecordKind,
        dueAt: Date,
        scheduleType: ScheduleType,
        intervalValue: Int?,
        advanceDays: [Int]
    ) async throws {
        let reminder = try validatedReminder(
            id: UUID(),
            petID: petID,
            sourceRecordID: sourceRecordID,
            title: title,
            kind: kind,
            dueAt: dueAt,
            scheduleType: scheduleType,
            intervalValue: intervalValue,
            advanceDays: advanceDays,
            isEnabled: true,
            lastCompletedAt: nil
        )

        try await reminderRepository?.save(reminder)
        reminders.append(reminder)
        selectedPetID = petID
        await scheduleNotifications(requestingAuthorization: true)
        if let location = await FamilySharingService.shared.ownedMutationLocation(for: petID) {
            await enqueueFamilyChange(.save(reminder, at: location))
        }
    }

    @discardableResult
    func addCarePlan(
        petID: UUID,
        template: CarePlanTemplate,
        startDate: Date,
        notificationTime: Date,
        selectedStepIDs: Set<String>
    ) async throws -> Int {
        guard let pet = pets.first(where: { $0.id == petID && $0.isActiveProfile }) else {
            throw ReminderValidationError.petNotFound
        }
        guard pet.species == template.species else {
            throw ReminderValidationError.templateSpeciesMismatch
        }

        let selectedSteps = template.steps.filter { selectedStepIDs.contains($0.id) }
        guard !selectedSteps.isEmpty else {
            throw ReminderValidationError.planStepsRequired
        }

        let calendar = Calendar.current
        let normalizedStartDate = calendar.startOfDay(for: startDate)
        let notificationTimeComponents = calendar.dateComponents([.hour, .minute], from: notificationTime)
        var newReminders: [ReminderItem] = []
        for step in selectedSteps {
            let dueDate = calendar.startOfDay(for: step.dueDate(from: normalizedStartDate, calendar: calendar))
            let dueAt = calendar.date(
                bySettingHour: notificationTimeComponents.hour ?? 0,
                minute: notificationTimeComponents.minute ?? 0,
                second: 0,
                of: dueDate
            ) ?? dueDate
            let isDuplicate = reminders.contains { reminder in
                reminder.petID == petID
                    && reminder.isEnabled
                    && reminder.kind == step.kind
                    && reminder.title == step.title
                    && calendar.isDate(reminder.dueAt, inSameDayAs: dueAt)
            }
            guard !isDuplicate else { continue }

            newReminders.append(try validatedReminder(
                id: UUID(),
                petID: petID,
                sourceRecordID: nil,
                title: step.title,
                kind: step.kind,
                dueAt: dueAt,
                scheduleType: step.scheduleType,
                intervalValue: step.intervalValue,
                advanceDays: step.advanceDays,
                isEnabled: true,
                lastCompletedAt: nil
            ))
        }

        guard !newReminders.isEmpty else {
            throw ReminderValidationError.planAlreadyExists
        }

        var persistedReminderIDs: [UUID] = []
        do {
            for reminder in newReminders {
                try await reminderRepository?.save(reminder)
                persistedReminderIDs.append(reminder.id)
            }
        } catch {
            for reminderID in persistedReminderIDs {
                try? await reminderRepository?.delete(reminderID: reminderID)
            }
            throw error
        }

        reminders.append(contentsOf: newReminders)
        selectedPetID = petID

        if let location = await FamilySharingService.shared.ownedMutationLocation(for: petID) {
            for reminder in newReminders {
                await enqueueFamilyChange(.save(reminder, at: location))
            }
        }

        let isAuthorized = await notificationScheduler.requestAuthorization()
        if isAuthorized {
            do {
                try await rescheduleNotifications()
            } catch {
                reminderPersistenceMessage = L10n.string("计划已保存，但部分系统通知安排失败，请稍后再试。")
            }
        } else {
            notificationPermissionMessage = L10n.string("计划已保存，但系统通知尚未开启。可稍后到 iPhone 设置中允许 Zoji 通知。")
        }

        return newReminders.count
    }

    func updateReminder(
        id: UUID,
        petID: UUID,
        title: String,
        kind: RecordKind,
        dueAt: Date,
        scheduleType: ScheduleType,
        intervalValue: Int?,
        advanceDays: [Int]
    ) async throws {
        let changedIDs = [id]
        beginChange(changedIDs)
        defer { endChange(changedIDs) }
        guard let index = reminders.firstIndex(where: { $0.id == id }) else { return }
        let originalReminder = reminders[index]
        let reminder = try validatedReminder(
            id: id,
            petID: petID,
            sourceRecordID: originalReminder.sourceRecordID,
            title: title,
            kind: kind,
            dueAt: dueAt,
            scheduleType: scheduleType,
            intervalValue: intervalValue,
            advanceDays: advanceDays,
            isEnabled: originalReminder.staysFinished(as: scheduleType, dueAt: dueAt) ? false : true,
            lastCompletedAt: originalReminder.lastCompletedAt,
            keepingDueAt: originalReminder.dueAt
        )

        try await reminderRepository?.save(reminder)
        if let index = reminders.firstIndex(where: { $0.id == id }) {
            reminders[index] = reminder
        }
        selectedPetID = petID
        await scheduleNotifications(requestingAuthorization: true)
        if let location = await FamilySharingService.shared.ownedMutationLocation(for: petID) {
            await enqueueFamilyChange(.save(reminder, replacing: originalReminder, at: location))
        }
    }

    @discardableResult
    func completeReminder(
        id: UUID, at completedAt: Date = .completionTime(), recordID: UUID = UUID()
    ) async throws -> Date? {
        guard let index = reminders.firstIndex(where: { $0.id == id }) else { return nil }
        let originalReminder = reminders[index]
        guard !originalReminder.isCompletionLocked(at: completedAt) else {
            throw ReminderCompletionError.currentCycleAlreadyCompleted
        }
        guard pets.contains(where: { $0.id == originalReminder.petID && $0.isActiveProfile }) else {
            throw HealthRecordValidationError.petNotFound
        }
        let outcome = ReminderCompletionRule.complete(originalReminder, at: completedAt, recordID: recordID)
        let reminder = outcome.reminder
        let completionRecord = outcome.record

        unqueuedCompletionIDs.formUnion([id, completionRecord.id])
        beginChange([id, completionRecord.id])
        defer {
            unqueuedCompletionIDs.subtract([id, completionRecord.id])
            endChange([id, completionRecord.id])
        }
        // Optimistically update the UI so the completion action feels immediate.
        let snapshot = ReminderCompletionSnapshot(
            before: originalReminder, completed: reminder, record: completionRecord
        )
        writesInProgress += 1
        recentCompletions[id] = snapshot
        reminders[index] = reminder
        var didPersistCompletionRecord = false
        do {
            try await healthRecordRepository?.save(completionRecord)
            didPersistCompletionRecord = healthRecordRepository != nil
            try await reminderRepository?.save(reminder)
            writesInProgress -= 1
        } catch {
            if didPersistCompletionRecord {
                try? await healthRecordRepository?.delete(recordID: completionRecord.id)
            }
            if let rollbackIndex = reminders.firstIndex(where: { $0.id == id }) {
                reminders[rollbackIndex] = originalReminder
            }
            // Only now is what others may read true again.
            writesInProgress -= 1
            throw error
        }
        if !records.contains(where: { $0.id == completionRecord.id }) { records.append(completionRecord) }
        // Queued right after it is stored: if the app were stopped in between,
        // the next refresh would make the reminder due again.
        func enqueue(at location: FamilyShareLocation) async {
            await enqueueFamilyChange(.complete(
                reminder, replacing: originalReminder, record: completionRecord, at: location
            ))
        }
        // First, because an upload may correct what is remembered.
        await completionHistory.remember(snapshot)
        let known = try? await FamilySharingLocalStore.shared.ownedLocation(for: originalReminder.petID)
        if let known { await enqueue(at: known) }
        await scheduleNotifications(requestingAuthorization: false)
        // Looked up online, which must not hold up the notifications.
        if known == nil,
           let location = await FamilySharingService.shared.ownedMutationLocation(for: originalReminder.petID) {
            await enqueue(at: location)
        }
        return outcome.nextDueAt
    }

    /// Moves the completion described by `plan` to another day. The record is
    /// kept and only its date changes; the next cycle is counted from that day.
    @discardableResult
    func changeReminderCompletion(_ plan: ReminderUndoPlan, to completedAt: Date) async throws -> ReminderItem {
        let changedIDs = [plan.completed.id] + (plan.record.map { [$0.id] } ?? [])
        beginChange(changedIDs)
        defer { endChange(changedIDs) }
        guard let index = reminders.firstIndex(where: { $0.id == plan.completed.id }) else {
            throw ReminderUndoError.noLongerLatest
        }
        let original = reminders[index]
        let move = try plan.moving(original, to: completedAt)
        let changed = move.reminder
        writesInProgress += 1
        recentCompletions[changed.id] = move.snapshot
        reminders[index] = changed

        var movedRecord: HealthRecord?
        var originalRecord: HealthRecord?
        do {
            // The record first: if the app is stopped in between, the reminder
            // still matches its snapshot and the day can be changed again.
            if let record = plan.record, var complete = try await healthRecordWithAttachments(id: record.id) {
                originalRecord = complete
                complete.occurredAt = completedAt
                complete.timeZoneIdentifier = TimeZone.autoupdatingCurrent.identifier
                try await healthRecordRepository?.save(complete)
                movedRecord = Self.withoutAttachmentData(complete)
            }
            try await reminderRepository?.save(changed)
            writesInProgress -= 1
        } catch {
            try? await reminderRepository?.save(original)
            if let originalRecord { try? await healthRecordRepository?.save(originalRecord) }
            if let rollbackIndex = reminders.firstIndex(where: { $0.id == original.id }) {
                reminders[rollbackIndex] = original
            }
            // Only now is what others may read true again.
            writesInProgress -= 1
            throw error
        }
        if let movedRecord, let index = records.firstIndex(where: { $0.id == movedRecord.id }) {
            records[index] = movedRecord
        }
        await completionHistory.remember(move.snapshot)
        await scheduleNotifications(requestingAuthorization: false)
        if let location = await FamilySharingService.shared.ownedMutationLocation(for: changed.petID) {
            let change = FamilyPendingChange.moveCompletion(
                expecting: original, to: changed, seen: plan.record, moved: movedRecord, at: location
            )
            if (try? await FamilySharingLocalStore.shared.moveUnsentCompletion(change)) != true {
                await enqueueFamilyChange(change)
            }
        }
        return changed
    }

    func reminderUndoPlan(for reminderID: UUID) async -> ReminderUndoPlan? {
        let snapshot = await completionHistory.snapshot(reminderID: reminderID)
        guard let reminder = reminders.first(where: { $0.id == reminderID }) else { return nil }
        return ReminderUndoPlan(reminder: reminder, records: records, reminders: reminders, snapshot: snapshot)
    }

    func reminder(completedBy record: HealthRecord) async -> ReminderItem? {
        let snapshot = await completionHistory.snapshot(recordID: record.id)
        return ReminderUndo.reminder(completedBy: record, in: reminders, snapshot: snapshot)
    }

    /// Takes back the completion described by `plan`: the reminder, the record
    /// and the notifications. The owner may take back anyone's completion; the
    /// family's copy follows once it has been checked for later changes.
    @discardableResult
    func undoReminderCompletion(_ plan: ReminderUndoPlan, deletingRecord: Bool) async throws -> ReminderItem {
        let changedIDs = [plan.completed.id] + (plan.record.map { [$0.id] } ?? [])
        beginChange(changedIDs)
        defer { endChange(changedIDs) }
        guard !plan.recordIsAmbiguous else { throw ReminderUndoError.ambiguousRecord }
        guard let index = reminders.firstIndex(where: { $0.id == plan.completed.id }),
              let restored = ReminderUndo.restoring(
                  reminders[index],
                  completed: plan.completed,
                  before: plan.before
              ) else {
            throw ReminderUndoError.noLongerLatest
        }
        let original = reminders[index]
        let deletedRecord = deletingRecord
            ? try plan.recordToDelete(records: records, reminders: reminders) : nil

        writesInProgress += 1
        // Applied before the first suspension, so a second tap finds nothing
        // left to undo.
        reminders[index] = restored
        var keptRecord: (original: HealthRecord, detached: HealthRecord)?
        do {
            try await reminderRepository?.save(restored)
            if let deletedRecord {
                try await healthRecordRepository?.delete(recordID: deletedRecord.id)
            } else if let record = plan.record,
                      let complete = try await healthRecordWithAttachments(id: record.id),
                      let detached = complete.detachedFromReminderCompletion() {
                try await healthRecordRepository?.save(detached)
                keptRecord = (complete, detached)
            }
            writesInProgress -= 1
        } catch {
            try? await reminderRepository?.save(original)
            if let rollbackIndex = reminders.firstIndex(where: { $0.id == original.id }) {
                reminders[rollbackIndex] = original
            }
            // Only now is what others may read true again.
            writesInProgress -= 1
            throw error
        }
        if let deletedRecord {
            records.removeAll { $0.id == deletedRecord.id }
        } else if let keptRecord, let index = records.firstIndex(where: { $0.id == keptRecord.detached.id }) {
            records[index] = Self.withoutAttachmentData(keptRecord.detached)
        }
        // The snapshot stays: if the family's copy refuses the undo, the
        // completion comes back and can be undone again. Until then it no
        // longer matches the reminder and is ignored.
        await scheduleNotifications(requestingAuthorization: false)
        if let location = await FamilySharingService.shared.ownedMutationLocation(for: restored.petID) {
            await enqueueFamilyUndo(.undoCompletion(
                expecting: original,
                restoring: restored,
                deleting: deletedRecord,
                at: location
            ))
            if let keptRecord {
                await enqueueFamilyChange(
                    .save(keptRecord.detached, replacing: keptRecord.original, at: location)
                )
            }
        }
        return restored
    }

    func deleteReminder(id: UUID) async throws {
        let changedIDs = [id]
        beginChange(changedIDs)
        defer { endChange(changedIDs) }
        let deletedReminder = reminders.first { $0.id == id }
        let familyLocation: FamilyShareLocation? = if let deletedReminder {
            await FamilySharingService.shared.ownedMutationLocation(for: deletedReminder.petID)
        } else { nil }
        try await reminderRepository?.delete(reminderID: id)
        reminders.removeAll { $0.id == id }
        await completionHistory.forget(reminderID: id)
        try? await rescheduleNotifications()
        if let deletedReminder, let familyLocation {
            await enqueueFamilyChange(.delete(deletedReminder, at: familyLocation))
        }
    }

    private func enqueueFamilyUndo(_ change: FamilyPendingChange) async {
        do {
            // A completion that never left this device needs no undo.
            if try await FamilySharingLocalStore.shared.cancelUnsentCompletion(reversedBy: change) { return }
        } catch {
            // Queued below instead, which has the same result.
        }
        await enqueueFamilyChange(change)
    }

    private func enqueueFamilyChange(_ change: FamilyPendingChange) async {
        do {
            try await FamilySharingLocalStore.shared.enqueue(change)
            NotificationCenter.default.post(
                name: FamilySharingService.pendingChangesDidUpdateNotification,
                object: nil
            )
        } catch {
            recordPersistenceMessage = String(localized: "修改已保存在本机，但暂时无法加入 iCloud 同步队列：\(error.localizedDescription)", locale: L10n.locale)
        }
    }

    private func recordsWithAttachmentData(petID: UUID) async throws -> [HealthRecord] {
        if let healthRecordRepository {
            return try await healthRecordRepository.listRecords(
                petID: petID,
                includingAttachmentData: true
            )
        }
        return records.filter { $0.petID == petID }
    }

    private static func withoutAttachmentData(_ record: HealthRecord) -> HealthRecord {
        var lightweight = record
        for index in lightweight.attachments.indices {
            lightweight.attachments[index].data = Data()
        }
        return lightweight
    }

    private func validatedPet(
        id: UUID,
        name: String,
        species: PetSpecies,
        breed: String?,
        sex: PetSex?,
        birthday: Date?,
        weightKilograms: Double?,
        weightEntries: [WeightEntry]? = nil,
        avatarData: Data?,
        avatarPresetID: String?,
        profileStatus: PetProfileStatus? = nil
    ) throws -> Pet {
        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedName.isEmpty else {
            throw PetValidationError.nameRequired
        }
        if let birthday, birthday > Date() {
            throw PetValidationError.birthdayInFuture
        }
        if let weightKilograms, weightKilograms <= 0 || weightKilograms > 200 {
            throw PetValidationError.weightOutOfRange
        }

        let trimmedBreed = breed?.trimmingCharacters(in: .whitespacesAndNewlines)
        return Pet(
            id: id,
            name: trimmedName,
            species: species,
            breed: trimmedBreed?.isEmpty == false ? trimmedBreed : nil,
            avatarData: avatarData,
            avatarPresetID: avatarPresetID,
            sex: sex,
            birthday: birthday,
            weightKilograms: weightKilograms,
            weightEntries: weightEntries,
            profileStatus: profileStatus
        )
    }

    private func validateWeightEntry(kilograms: Double, measuredAt: Date) throws {
        guard kilograms > 0, kilograms <= 200 else {
            throw WeightEntryValidationError.weightOutOfRange
        }
        guard measuredAt <= Date() else {
            throw WeightEntryValidationError.dateInFuture
        }
    }

    /// The list may have changed while the pet was saved.
    private func replaceListed(_ pet: Pet) {
        if let index = pets.firstIndex(where: { $0.id == pet.id }) {
            pets[index] = pet
        }
    }

    private func persistUpdatedPet(_ pet: Pet, replacing basePet: Pet) async throws {
        let changedIDs = [pet.id]
        beginChange(changedIDs)
        defer { endChange(changedIDs) }
        try await petRepository?.save(pet)
        replaceListed(pet)
        if let location = await FamilySharingService.shared.ownedMutationLocation(for: pet.id) {
            try? await FamilySharingLocalStore.shared.upsertCachedOwnedPet(pet, location: location)
            await enqueueFamilyChange(.save(pet, replacing: basePet, at: location))
        }
    }

    private func validatedHealthRecord(
        id: UUID,
        petID: UUID,
        kind: RecordKind,
        title: String,
        occurredAt: Date,
        providerName: String?,
        costCents: Int?,
        currencyCode: String? = nil,
        timeZoneIdentifier: String? = TimeZone.autoupdatingCurrent.identifier,
        notes: String?,
        attachments: [HealthRecordAttachment]
    ) throws -> HealthRecord {
        guard pets.contains(where: { $0.id == petID && $0.isActiveProfile }) else {
            throw HealthRecordValidationError.petNotFound
        }
        let trimmedTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedTitle.isEmpty else {
            throw HealthRecordValidationError.titleRequired
        }
        guard occurredAt <= Date() else {
            throw HealthRecordValidationError.dateInFuture
        }
        let normalizedCurrencyCode = RegionalFormat.normalizedCurrencyCode(currencyCode ?? "CNY")
        if let costCents,
           costCents < 0 || costCents > RegionalFormat.maximumMinorUnits(code: normalizedCurrencyCode) {
            throw HealthRecordValidationError.costOutOfRange
        }
        let trimmedNotes = notes?.trimmingCharacters(in: .whitespacesAndNewlines)
        if let trimmedNotes, trimmedNotes.count > 5_000 {
            throw HealthRecordValidationError.detailsTooLong
        }
        try HealthRecordAttachmentPolicy.validate(attachments)

        let trimmedProvider = providerName?.trimmingCharacters(in: .whitespacesAndNewlines)
        return HealthRecord(
            id: id,
            petID: petID,
            kind: kind,
            title: trimmedTitle,
            occurredAt: occurredAt,
            providerName: trimmedProvider?.isEmpty == false ? trimmedProvider : nil,
            costCents: costCents,
            currencyCode: costCents == nil ? nil : normalizedCurrencyCode,
            timeZoneIdentifier: timeZoneIdentifier,
            notes: trimmedNotes?.isEmpty == false ? trimmedNotes : nil,
            attachments: attachments
        )
    }

    private func validatedReminder(
        id: UUID,
        petID: UUID,
        sourceRecordID: UUID?,
        title: String,
        kind: RecordKind,
        dueAt: Date,
        scheduleType: ScheduleType,
        intervalValue: Int?,
        advanceDays: [Int],
        isEnabled: Bool,
        lastCompletedAt: Date?,
        keepingDueAt originalDueAt: Date? = nil
    ) throws -> ReminderItem {
        guard pets.contains(where: { $0.id == petID && $0.isActiveProfile }) else {
            throw ReminderValidationError.petNotFound
        }
        let trimmedTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedTitle.isEmpty else {
            throw ReminderValidationError.titleRequired
        }
        // An overdue reminder may be renamed without giving up its date.
        guard dueAt >= Calendar.current.startOfDay(for: Date())
            || originalDueAt.map({ Calendar.current.isDate(dueAt, inSameDayAs: $0) }) == true else {
            throw ReminderValidationError.dateInPast
        }
        if scheduleType != .oneOff {
            guard let intervalValue, (1 ... 3650).contains(intervalValue) else {
                throw ReminderValidationError.invalidInterval
            }
        }
        let normalizedAdvanceDays = Array(Set(advanceDays)).sorted(by: >)
        guard !normalizedAdvanceDays.isEmpty,
              normalizedAdvanceDays.allSatisfy({ (0 ... 30).contains($0) }) else {
            throw ReminderValidationError.invalidAdvanceDays
        }

        return ReminderItem(
            id: id,
            petID: petID,
            sourceRecordID: sourceRecordID,
            title: trimmedTitle,
            kind: kind,
            dueAt: MonthlyAnchor.picked(dueAt, replacing: originalDueAt),
            scheduleType: scheduleType,
            intervalValue: scheduleType == .oneOff ? nil : intervalValue,
            advanceDays: normalizedAdvanceDays,
            isEnabled: isEnabled,
            lastCompletedAt: lastCompletedAt
        )
    }

    private func scheduleNotifications(requestingAuthorization: Bool) async {
        if requestingAuthorization {
            let isAuthorized = await notificationScheduler.requestAuthorization()
            if !isAuthorized {
                notificationPermissionMessage = L10n.string("提醒已保存，但系统通知尚未开启。可稍后到 iPhone 设置中允许 Zoji 通知。")
                return
            }
        }
        do {
            try await rescheduleNotifications()
        } catch {
            reminderPersistenceMessage = L10n.string("提醒已保存，但系统通知安排失败，请稍后再试。")
        }
    }
}

enum PetValidationError: LocalizedError {
    case nameRequired
    case birthdayInFuture
    case weightOutOfRange

    var errorDescription: String? {
        switch self {
        case .nameRequired: L10n.string("请填写宠物名字。")
        case .birthdayInFuture: L10n.string("生日不能晚于今天。")
        case .weightOutOfRange:
            RegionalFormat.usesPounds
                ? L10n.string("请输入 0 到 440 磅之间的体重。")
                : L10n.string("请输入 0 到 200 千克之间的体重。")
        }
    }
}

enum WeightEntryValidationError: LocalizedError {
    case petNotFound
    case entryNotFound
    case weightOutOfRange
    case dateInFuture

    var errorDescription: String? {
        switch self {
        case .petNotFound: L10n.string("找不到这份宠物档案。")
        case .entryNotFound: L10n.string("找不到这条体重记录。")
        case .weightOutOfRange:
            RegionalFormat.usesPounds
                ? L10n.string("请输入 0 到 440 磅之间的体重。")
                : L10n.string("请输入 0 到 200 千克之间的体重。")
        case .dateInFuture: L10n.string("称重日期不能晚于今天。")
        }
    }
}

enum HealthRecordValidationError: LocalizedError {
    case petNotFound
    case titleRequired
    case dateInFuture
    case costOutOfRange
    case detailsTooLong

    var errorDescription: String? {
        switch self {
        case .petNotFound: L10n.string("请先选择宠物。")
        case .titleRequired: L10n.string("请填写记录名称。")
        case .dateInFuture: L10n.string("记录日期不能晚于今天。")
        case .costOutOfRange: L10n.string("费用应在 0 到 100 万之间。")
        case .detailsTooLong: L10n.string("详情请控制在 5000 个字以内。")
        }
    }
}

enum ReminderValidationError: LocalizedError {
    case petNotFound
    case titleRequired
    case dateInPast
    case invalidInterval
    case invalidAdvanceDays
    case templateSpeciesMismatch
    case planStepsRequired
    case planAlreadyExists

    var errorDescription: String? {
        switch self {
        case .petNotFound: L10n.string("请先选择宠物。")
        case .titleRequired: L10n.string("请填写提醒名称。")
        case .dateInPast: L10n.string("提醒日期不能早于今天。")
        case .invalidInterval: L10n.string("请选择有效的重复周期。")
        case .invalidAdvanceDays: L10n.string("请至少选择一个提前通知日期。")
        case .templateSpeciesMismatch: L10n.string("这套计划不适用于当前宠物类型。")
        case .planStepsRequired: L10n.string("请至少选择一个计划项目。")
        case .planAlreadyExists: L10n.string("所选项目已经在提醒列表中，无需重复添加。")
        }
    }
}

enum ReminderCompletionError: LocalizedError {
    case currentCycleAlreadyCompleted

    var errorDescription: String? {
        switch self {
        case .currentCycleAlreadyCompleted:
            L10n.string("本周期已经完成，下次到期后才能再次记录。")
        }
    }
}

extension AppStore {
    static var preview: AppStore {
        makePreview()
    }

    static func live(
        petRepository: any PetRepository,
        healthRecordRepository: (any HealthRecordRepository)? = nil,
        reminderRepository: (any ReminderRepository)? = nil,
        notificationScheduler: any ReminderNotificationScheduling = NoOpReminderNotificationScheduler()
    ) -> AppStore {
        AppStore(
            selectedPetID: nil,
            pets: [],
            reminders: [],
            records: [],
            hospitals: [],
            petRepository: petRepository,
            healthRecordRepository: healthRecordRepository,
            reminderRepository: reminderRepository,
            notificationScheduler: notificationScheduler
        )
    }

    private static func makePreview(petRepository: (any PetRepository)? = nil) -> AppStore {
        let petID = UUID(uuidString: "3D2B3950-2272-49EF-A98C-5BEDFF9A553B")!
        let secondPetID = UUID(uuidString: "783181A1-1B7C-465F-A58D-2427A60CA22C")!
        let calendar = Calendar.current
        let now = Date()

        return AppStore(
            selectedPetID: petID,
            pets: [
                Pet(id: petID, name: "团子", species: .cat, breed: "英短", avatarSymbol: "cat.fill"),
                Pet(id: secondPetID, name: "可乐", species: .dog, breed: "柯基", avatarSymbol: "dog.fill")
            ],
            reminders: [
                ReminderItem(id: UUID(), petID: petID, title: "体内驱虫", kind: .internalDeworming, dueAt: calendar.date(byAdding: .day, value: -2, to: now)!),
                ReminderItem(id: UUID(), petID: petID, title: "年度疫苗", kind: .vaccine, dueAt: calendar.date(byAdding: .day, value: 6, to: now)!, scheduleType: .calendarYears, intervalValue: 1),
                ReminderItem(id: UUID(), petID: petID, title: "洗澡护理", kind: .bathGrooming, dueAt: calendar.date(byAdding: .day, value: 18, to: now)!, scheduleType: .intervalDays, intervalValue: 30)
            ],
            records: [
                HealthRecord(id: UUID(), petID: petID, kind: .medicalVisit, title: "年度体检", occurredAt: calendar.date(byAdding: .day, value: -12, to: now)!, providerName: "安宁动物医院", costCents: 36800),
                HealthRecord(id: UUID(), petID: petID, kind: .bathGrooming, title: "洗澡护理", occurredAt: calendar.date(byAdding: .day, value: -30, to: now)!, providerName: "毛球宠物", costCents: 12800),
                HealthRecord(id: UUID(), petID: petID, kind: .vaccine, title: "猫三联", occurredAt: calendar.date(byAdding: .month, value: -10, to: now)!, providerName: "安宁动物医院", costCents: 24000)
            ],
            hospitals: [
                HospitalSummary(id: "preview-animal-hospital-1", name: "安宁动物医院", address: "长宁区示例路 128 号", latitude: 31.2184, longitude: 121.4103, distanceMeters: 860, phoneNumber: "021-12345678", isFavorite: true),
                HospitalSummary(id: "preview-animal-hospital-2", name: "贝康宠物医院", address: "静安区示例街 66 号", latitude: 31.2312, longitude: 121.4431, distanceMeters: 1800, isFavorite: false)
            ],
            petRepository: petRepository
        )
    }
}
