import Foundation

/// What a person typed for a health record, before it is checked and saved.
struct HealthRecordDraft: Equatable {
    var petID: UUID
    var kind: RecordKind
    var title = ""
    var occurredAt = Date()
    var providerName = ""
    var costAmount = ""
    var currencyCode = RegionalFormat.defaultCurrencyCode
    var notes = ""

    func costMinorUnits() throws -> Int? {
        let trimmed = costAmount.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        guard let minorUnits = RegionalFormat.minorUnits(from: trimmed, code: currencyCode) else {
            throw HealthRecordValidationError.costOutOfRange
        }
        return minorUnits
    }

    /// Fills only what is still empty, and returns the sentence to show.
    mutating func apply(_ result: MedicalRecordRecognitionResult) -> String {
        let trimmedText = result.text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedText.isEmpty else {
            return L10n.string("没有识别到清晰文字，请尝试更清晰的图片")
        }

        var filledFields: [String] = []
        let existingNotes = notes.trimmingCharacters(in: .whitespacesAndNewlines)
        if existingNotes.isEmpty {
            notes = String(trimmedText.prefix(5_000))
            filledFields.append(L10n.string("详情"))
        } else if !existingNotes.contains(trimmedText), notes.count < 5_000 {
            let separator = "\n\n"
            let remainingCount = max(0, 5_000 - notes.count - separator.count)
            if remainingCount > 0 {
                notes += separator + String(trimmedText.prefix(remainingCount))
                filledFields.append(L10n.string("详情（已追加）"))
            }
        }

        if (title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || title == kind.suggestedTitle),
           let diagnosis = result.suggestedTitle {
            title = String(diagnosis.prefix(40))
            filledFields.append(L10n.string("记录名称"))
        }

        if providerName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
           let provider = result.suggestedProvider {
            providerName = provider
            filledFields.append(L10n.string("医院/机构"))
        }

        if costAmount.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
           let cost = result.suggestedCost {
            costAmount = RegionalFormat.numberInputString(cost)
            filledFields.append(L10n.string("费用"))
        }

        guard !filledFields.isEmpty else {
            return L10n.string("文字识别完成；已有内容未被覆盖")
        }
        let fieldSummary = filledFields.joined(separator: L10n.usesEnglish ? ", " : "、")
        return String(localized: "已辅助填写：\(fieldSummary)", locale: L10n.locale)
    }
}

struct LinkedReminderDraft: Equatable {
    var dueAt = Calendar.current.date(byAdding: .month, value: 1, to: Date()) ?? Date()
    var repeatOption = ReminderRepeatOption.none
    var customIntervalDays = "20"
    var advanceDays: Set<Int> = [1, 0]

    func intervalValue() throws -> Int? {
        guard !advanceDays.isEmpty else { throw ReminderValidationError.invalidAdvanceDays }
        guard repeatOption == .customDays else { return repeatOption.intervalValue }
        guard let days = Int(customIntervalDays), (1 ... 3650).contains(days) else {
            throw ReminderValidationError.invalidInterval
        }
        return days
    }
}

/// Saves records, weights and linked reminders to the place the pet lives in:
/// this device for the owner, the shared zone for a pet shared by family.
@MainActor
struct RecordWriter {
    let store: AppStore
    let familyStore: FamilySharingStore

    func save(
        _ draft: HealthRecordDraft,
        replacing record: HealthRecord? = nil,
        attachments: [HealthRecordAttachment],
        sharedPet: FamilySharedPet?
    ) async throws -> UUID {
        let costCents = try draft.costMinorUnits()
        if let sharedPet {
            let provider = draft.providerName.trimmingCharacters(in: .whitespacesAndNewlines)
            let notes = draft.notes.trimmingCharacters(in: .whitespacesAndNewlines)
            let savedRecord = HealthRecord(
                id: record?.id ?? UUID(),
                petID: draft.petID,
                kind: draft.kind,
                title: draft.title.trimmingCharacters(in: .whitespacesAndNewlines),
                occurredAt: draft.occurredAt,
                providerName: provider.isEmpty ? nil : provider,
                costCents: costCents,
                currencyCode: draft.kind == .life ? nil : draft.currencyCode,
                timeZoneIdentifier: record.map { $0.timeZone(afterMovingTo: draft.occurredAt) }
                            ?? TimeZone.autoupdatingCurrent.identifier,
                notes: notes.isEmpty ? nil : notes,
                attachments: attachments
            )
            guard !savedRecord.title.isEmpty else {
                throw HealthRecordValidationError.titleRequired
            }
            guard savedRecord.occurredAt <= Date() else {
                throw HealthRecordValidationError.dateInFuture
            }
            try HealthRecordAttachmentPolicy.validate(savedRecord.attachments)
            try await familyStore.saveHealthRecord(savedRecord, in: sharedPet)
            return savedRecord.id
        }
        if let record {
            try await store.updateHealthRecord(
                id: record.id,
                kind: draft.kind,
                title: draft.title,
                occurredAt: draft.occurredAt,
                providerName: draft.providerName,
                costCents: costCents,
                currencyCode: draft.currencyCode,
                notes: draft.notes,
                attachments: attachments
            )
            return record.id
        }
        return try await store.addHealthRecord(
            petID: draft.petID,
            kind: draft.kind,
            title: draft.title,
            occurredAt: draft.occurredAt,
            providerName: draft.providerName,
            costCents: costCents,
            currencyCode: draft.currencyCode,
            notes: draft.notes,
            attachments: attachments
        ).id
    }

    /// `reminder == nil` removes the linked reminder, if there was one.
    func saveLinkedReminder(
        _ reminder: LinkedReminderDraft?,
        replacing linkedReminderID: UUID? = nil,
        recordID: UUID,
        record: HealthRecordDraft,
        sharedPet: FamilySharedPet?
    ) async throws {
        guard let reminder else {
            guard let linkedReminderID else { return }
            if let sharedPet {
                guard let existing = sharedPet.reminders.first(where: { $0.id == linkedReminderID }) else { return }
                try await familyStore.deleteReminder(existing, in: sharedPet)
            } else {
                try await store.deleteReminder(id: linkedReminderID)
            }
            return
        }

        let intervalValue = try reminder.intervalValue()
        if let sharedPet {
            try await familyStore.saveReminder(ReminderItem(
                id: linkedReminderID ?? UUID(),
                petID: record.petID,
                sourceRecordID: recordID,
                title: record.title.trimmingCharacters(in: .whitespacesAndNewlines),
                kind: record.kind,
                dueAt: reminder.dueAt,
                scheduleType: reminder.repeatOption.scheduleType,
                intervalValue: intervalValue,
                advanceDays: reminder.advanceDays.sorted(by: >),
                isEnabled: true,
                lastCompletedAt: sharedPet.reminders.first(where: { $0.id == linkedReminderID })?.lastCompletedAt
            ), in: sharedPet)
        } else if let linkedReminderID {
            try await store.updateReminder(
                id: linkedReminderID,
                petID: record.petID,
                title: record.title,
                kind: record.kind,
                dueAt: reminder.dueAt,
                scheduleType: reminder.repeatOption.scheduleType,
                intervalValue: intervalValue,
                advanceDays: Array(reminder.advanceDays)
            )
        } else {
            try await store.addReminder(
                petID: record.petID,
                sourceRecordID: recordID,
                title: record.title,
                kind: record.kind,
                dueAt: reminder.dueAt,
                scheduleType: reminder.repeatOption.scheduleType,
                intervalValue: intervalValue,
                advanceDays: Array(reminder.advanceDays)
            )
        }
    }

    func saveWeight(
        kilograms: Double,
        measuredAt: Date,
        petID: UUID,
        replacing entry: WeightEntry? = nil,
        sharedPet: FamilySharedPet?
    ) async throws {
        switch (entry, sharedPet) {
        case (let entry?, let sharedPet?):
            try await familyStore.updateWeightEntry(
                petID: petID, entryID: entry.id, kilograms: kilograms, measuredAt: measuredAt, in: sharedPet
            )
        case (nil, let sharedPet?):
            try await familyStore.addWeightEntry(
                petID: petID, kilograms: kilograms, measuredAt: measuredAt, in: sharedPet
            )
        case (let entry?, nil):
            try await store.updateWeightEntry(
                petID: petID, entryID: entry.id, kilograms: kilograms, measuredAt: measuredAt
            )
        case (nil, nil):
            try await store.addWeightEntry(petID: petID, kilograms: kilograms, measuredAt: measuredAt)
        }
    }
}
