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
    /// Taken away by the user. What was typed stays until the sheet closes, so
    /// adding the field again brings it back, but it is not saved.
    private var removedDetails: Set<Detail> = []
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
    /// The name filled in for the last chosen kind, so it can be told apart
    /// from one the user typed however many kinds or pets come in between.
    @ObservationIgnored private var suggestedTitle = ""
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
        guard case .record(let kind) = kind else { return [] }
        // Words and photos of a moment are always shown; a place can be added.
        let available: [Detail] = kind == .life ? [.provider] : Detail.allCases
        return available.filter { !details.contains($0) }
    }

    func title(of detail: Detail) -> String {
        detail == .provider && kind == .photo ? L10n.string("地点") : detail.title
    }

    func select(_ newPet: SelectedPet) {
        guard newPet.id != pet.id, savedRecord == nil, !isSaving else { return }
        // A number typed before noticing the wrong pet stays, unless it was in
        // the other unit.
        let keepsWeight = weight != lastWeightText
            && (newPet.pet.species == .bird) == (pet.pet.species == .bird)
        pet = newPet
        if let kind, !kinds.contains(kind) { self.kind = nil }
        if !keepsWeight { fillLastWeight() }
        revealFilledDetails()
    }

    func select(_ newKind: QuickLogKind) {
        guard newKind != kind, !isSaving else { return }
        if case .record(let newRecordKind) = newKind {
            // A name the user typed survives switching between kinds.
            if title.isEmpty || title == suggestedTitle { title = newRecordKind.suggestedTitle }
            suggestedTitle = newRecordKind.suggestedTitle
        }
        kind = newKind
        // A moment always shows its words and photos, so they count again.
        if newKind == .photo { removedDetails.subtract([.notes, .attachments]) }
        revealFilledDetails()
    }

    /// Nothing is ever saved without being visible.
    private func revealFilledDetails() {
        for detail in Detail.allCases where isFilled(detail) && !removedDetails.contains(detail) { add(detail) }
    }

    private func isFilled(_ detail: Detail) -> Bool {
        switch detail {
        case .notes: !notes.trimmed.isEmpty
        case .cost: !costAmount.trimmed.isEmpty
        case .provider: !providerName.trimmed.isEmpty
        case .attachments: !attachments.attachments.isEmpty
        case .reminder: false
        }
    }

    /// Filled in and not taken away again.
    private func isKept(_ detail: Detail) -> Bool {
        detail == .reminder ? details.contains(.reminder) : isFilled(detail) && !removedDetails.contains(detail)
    }

    func add(_ detail: Detail) {
        removedDetails.remove(detail)
        guard !details.contains(detail) else { return }
        details.append(detail)
    }

    func remove(_ detail: Detail) {
        details.removeAll { $0 == detail }
        removedDetails.insert(detail)
    }

    /// Something filled in earlier has no place in the chosen kind.
    var leavesSomethingBehind: Bool {
        let hasTypedTitle = !title.trimmed.isEmpty && title != suggestedTitle
        let hasTypedWeight = weight != lastWeightText
        return switch kind {
        case .weight: hasTypedTitle || Detail.allCases.contains(where: isKept)
        case .photo: hasTypedTitle || hasTypedWeight || isKept(.cost) || isKept(.reminder)
        case .record: hasTypedWeight
        case nil: false
        }
    }

    /// Closing the sheet would lose something the user typed or added.
    var hasContent: Bool {
        Detail.allCases.contains(where: isFilled) || details.contains(.reminder)
            || (!title.trimmed.isEmpty && title != suggestedTitle) || weight != lastWeightText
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

    private var lastWeightText: String {
        (lastWeight?.kilograms ?? pet.pet.weightKilograms).map {
            RegionalFormat.massInputString(fromKilograms: $0, species: pet.pet.species)
        } ?? ""
    }

    private func fillLastWeight() { weight = lastWeightText }

    private func enteredKilograms() throws -> Double {
        let species = pet.pet.species
        guard let value = RegionalFormat.parseNumber(weight) else { throw QuickLogError.unreadableWeight(species) }
        // Unchanged from last time: keep the stored value, not its rounded display.
        if let last = lastWeight,
           weight == RegionalFormat.massInputString(fromKilograms: last.kilograms, species: species) {
            return last.kilograms
        }
        let kilograms = RegionalFormat.kilograms(fromDisplayedMass: value, species: species)
        guard kilograms > 0, kilograms <= 200 else {
            if species == .bird { throw QuickLogError.birdWeightOutOfRange }
            throw WeightEntryValidationError.weightOutOfRange
        }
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
        // Everything goes to the pet that was chosen when Save was tapped.
        let pet = pet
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
                try await saveRecord(recordKind, for: pet, using: writer)
            }
            return true
        } catch {
            errorMessage = error.localizedDescription
            return false
        }
    }

    private func saveRecord(_ kind: RecordKind, for pet: SelectedPet, using writer: RecordWriter) async throws {
        var draft = draft(for: kind)
        let linkedReminder = details.contains(.reminder) && kind != .life ? reminder : nil
        // Checked before the record is written, so nothing is half saved.
        _ = try linkedReminder?.intervalValue()
        if let linkedReminder, linkedReminder.dueAt < Calendar.current.startOfDay(for: Date()) {
            throw ReminderValidationError.dateInPast
        }
        if kind == .life {
            guard attachments.attachments.allSatisfy({ $0.kind == .image }) else { throw QuickLogError.photosOnly }
            // The catalog key, so a photo-only entry follows a later language change.
            draft.title = draft.notes.trimmed.split(whereSeparator: \.isNewline).first
                .map { String(String($0).trimmed.prefix(40)) } ?? "生活记录"
        }
        let recordID = try await writer.save(
            draft,
            replacing: savedRecord,
            attachments: kind == .life || isKept(.attachments) ? attachments.attachments : [],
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
        var draft = HealthRecordDraft(petID: pet.pet.id, kind: kind, title: title, occurredAt: occurredAt())
        // A moment always shows its words, whatever was done to the field before.
        draft.notes = kind == .life || isKept(.notes) ? notes : ""
        draft.providerName = isKept(.provider) ? providerName : ""
        guard kind != .life else { return draft }
        draft.costAmount = isKept(.cost) ? costAmount : ""
        draft.currencyCode = currencyCode
        return draft
    }

    /// Opens whichever fields text recognition filled in.
    func apply(_ result: MedicalRecordRecognitionResult) -> String {
        guard case .record(let kind) = kind else { return "" }
        var draft = draft(for: kind)
        let before = draft
        let message = draft.apply(result)
        title = draft.title
        if draft.notes != before.notes { notes = draft.notes; removedDetails.remove(.notes) }
        if draft.providerName != before.providerName { providerName = draft.providerName; removedDetails.remove(.provider) }
        if draft.costAmount != before.costAmount { costAmount = draft.costAmount; removedDetails.remove(.cost) }
        revealFilledDetails()
        return message
    }
}

enum QuickLogError: LocalizedError {
    case unreadableWeight(PetSpecies)
    case birdWeightOutOfRange
    case photosOnly

    var errorDescription: String? {
        switch self {
        case .unreadableWeight(.bird): L10n.string("请输入正确的克数，例如 35.5。")
        case .unreadableWeight: L10n.string("请输入正确的体重，例如 4.5。")
        case .birdWeightOutOfRange: L10n.string("请检查体重数值，单位为克（g）。")
        case .photosOnly: L10n.string("照片记录只能放图片，请先移除 PDF。")
        }
    }
}

private extension String {
    var trimmed: String { trimmingCharacters(in: .whitespacesAndNewlines) }
}
