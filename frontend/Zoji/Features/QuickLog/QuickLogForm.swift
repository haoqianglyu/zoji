import Foundation
import Observation

/// What is being logged. Kept outside the sheet's layout so folding or
/// rotating the phone never loses what was typed.
@MainActor
@Observable
final class QuickLogForm: Identifiable {
    enum Day: Hashable { case today, yesterday, other }

    enum Detail: CaseIterable, Identifiable {
        case notes, cost, provider, attachments, reminder

        var id: Self { self }

        var title: String {
            switch self {
            case .notes: L10n.string("备注")
            case .cost: L10n.string("费用")
            case .provider: L10n.string("医院 / 机构")
            case .attachments: L10n.string("照片或附件")
            case .reminder: L10n.string("下次提醒")
            }
        }
    }

    private(set) var pet: SelectedPet
    private(set) var kind: QuickLogKind?
    private(set) var details: [Detail] = []
    var title = ""
    var notes = ""
    var costAmount = ""
    var currencyCode = RegionalFormat.defaultCurrencyCode
    var providerName = ""
    var weight = ""
    var day = Day.today
    var otherDate = Date()
    var reminder = LinkedReminderDraft()
    let attachments = RecordAttachmentController()
    var errorMessage: String?
    private(set) var isSaving = false
    /// Set once the record itself is stored, so trying again after a failed
    /// reminder updates it instead of adding a second one.
    @ObservationIgnored private var savedRecord: HealthRecord?

    init(pet: SelectedPet, kind: QuickLogKind?) {
        self.pet = pet
        fillLastWeight()
        if let kind { select(kind) }
    }

    var kinds: [QuickLogKind] { QuickLogKind.all(for: pet.pet.species) }

    var addableDetails: [Detail] {
        guard case .record(let kind) = kind, kind != .life else { return [] }
        return Detail.allCases.filter { !details.contains($0) }
    }

    func select(_ newPet: SelectedPet) {
        guard newPet.id != pet.id, savedRecord == nil else { return }
        pet = newPet
        if let kind, !kinds.contains(kind) {
            self.kind = nil
            details = []
        }
        fillLastWeight()
    }

    func select(_ newKind: QuickLogKind) {
        guard newKind != kind else { return }
        if case .record(let newRecordKind) = newKind {
            let oldDefault = if case .record(let old) = kind { old.defaultTitle } else { "" }
            // A name the user typed survives switching between kinds.
            if title.isEmpty || title == oldDefault { title = newRecordKind.defaultTitle }
        }
        kind = newKind
    }

    func add(_ detail: Detail) {
        guard !details.contains(detail) else { return }
        details.append(detail)
    }

    // MARK: Weight

    var lastWeight: WeightEntry? { pet.pet.sortedWeightEntries.last }

    private var weightStep: Double { pet.pet.species == .bird ? 1 : 0.1 }

    func stepWeight(up: Bool) {
        let current = RegionalFormat.parseNumber(weight) ?? 0
        let next = max(0, ((current + (up ? weightStep : -weightStep)) * 100).rounded() / 100)
        weight = next.formatted(
            .number.precision(.fractionLength(0 ... 2)).grouping(.never).locale(L10n.locale)
        )
    }

    private func fillLastWeight() {
        weight = (lastWeight?.kilograms ?? pet.pet.weightKilograms).map {
            RegionalFormat.massInputString(fromKilograms: $0, species: pet.pet.species)
        } ?? ""
    }

    private func enteredKilograms() throws -> Double {
        let species = pet.pet.species
        guard let value = RegionalFormat.parseNumber(weight) else { throw QuickLogError.unreadableWeight(species) }
        // Unchanged from last time: keep the stored value, not its rounded display.
        if let last = lastWeight,
           weight == RegionalFormat.massInputString(fromKilograms: last.kilograms, species: species) {
            return last.kilograms
        }
        let kilograms = RegionalFormat.kilograms(fromDisplayedMass: value, species: species)
        guard kilograms > 0, kilograms <= 200 else { throw WeightEntryValidationError.weightOutOfRange }
        return kilograms
    }

    // MARK: Saving

    var canSave: Bool {
        guard !isSaving, !attachments.isLoadingAttachments, pet.canEdit else { return false }
        return switch kind {
        case nil: false
        case .weight: !weight.trimmed.isEmpty
        case .record(.life): !notes.trimmed.isEmpty || !attachments.attachments.isEmpty
        case .record: !title.trimmed.isEmpty
        }
    }

    func occurredAt(now: Date = Date(), calendar: Calendar = .current) -> Date {
        switch day {
        case .today: now
        case .yesterday: calendar.date(byAdding: .day, value: -1, to: now) ?? now
        case .other: min(otherDate, now)
        }
    }

    /// - Returns: whether everything was saved. Otherwise `errorMessage` says why.
    func save(using writer: RecordWriter) async -> Bool {
        guard canSave, let kind else { return false }
        isSaving = true
        defer { isSaving = false }
        do {
            switch kind {
            case .weight:
                try await writer.saveWeight(
                    kilograms: enteredKilograms(),
                    measuredAt: occurredAt(),
                    petID: pet.pet.id,
                    sharedPet: pet.sharedPet
                )
            case .record(let recordKind):
                try await saveRecord(recordKind, using: writer)
            }
            return true
        } catch {
            errorMessage = error.localizedDescription
            return false
        }
    }

    private func saveRecord(_ kind: RecordKind, using writer: RecordWriter) async throws {
        var draft = draft(for: kind)
        let linkedReminder = details.contains(.reminder) && kind != .life ? reminder : nil
        // Checked before the record is written, so nothing is half saved.
        _ = try linkedReminder?.intervalValue()
        if let linkedReminder, linkedReminder.dueAt < Calendar.current.startOfDay(for: Date()) {
            throw ReminderValidationError.dateInPast
        }
        if kind == .life {
            // The catalog key, so a photo-only entry follows a later language change.
            draft.title = draft.notes.trimmed.split(whereSeparator: \.isNewline).first
                .map { String(String($0).trimmed.prefix(40)) } ?? "生活记录"
        }
        let recordID = try await writer.save(
            draft,
            replacing: savedRecord,
            attachments: attachments.attachments,
            sharedPet: pet.sharedPet
        )
        savedRecord = HealthRecord(
            id: recordID, petID: draft.petID, kind: kind, title: draft.title, occurredAt: draft.occurredAt
        )
        try await writer.saveLinkedReminder(
            linkedReminder,
            recordID: recordID,
            record: draft,
            sharedPet: pet.sharedPet
        )
    }

    func draft(for kind: RecordKind) -> HealthRecordDraft {
        var draft = HealthRecordDraft(petID: pet.pet.id, kind: kind, title: title, occurredAt: occurredAt(), notes: notes)
        guard kind != .life else { return draft }
        draft.providerName = providerName
        draft.costAmount = costAmount
        draft.currencyCode = currencyCode
        return draft
    }

    /// Opens whichever fields text recognition filled in.
    func apply(_ result: MedicalRecordRecognitionResult) -> String {
        guard case .record(let kind) = kind else { return "" }
        var draft = draft(for: kind)
        let message = draft.apply(result)
        title = draft.title
        notes = draft.notes
        providerName = draft.providerName
        costAmount = draft.costAmount
        if !notes.isEmpty { add(.notes) }
        if !costAmount.isEmpty { add(.cost) }
        if !providerName.isEmpty { add(.provider) }
        return message
    }
}

enum QuickLogError: LocalizedError {
    case unreadableWeight(PetSpecies)

    var errorDescription: String? {
        switch self {
        case .unreadableWeight(.bird): L10n.string("请输入正确的克数，例如 35.5。")
        case .unreadableWeight: L10n.string("请输入正确的体重，例如 4.5。")
        }
    }
}

private extension String {
    var trimmed: String { trimmingCharacters(in: .whitespacesAndNewlines) }
}
