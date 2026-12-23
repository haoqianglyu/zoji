import Foundation

/// Something the quick log can record: a weight, a moment, or a care record.
enum QuickLogKind: Hashable, Identifiable {
    case weight
    case record(RecordKind)

    static let photo = Self.record(.life)

    var id: String {
        switch self {
        case .weight: "weight"
        case .record(let kind): kind.rawValue
        }
    }

    var displayName: String {
        switch self {
        case .weight: L10n.string("体重")
        case .record(.life): L10n.string("quicklog.photo")
        case .record(let kind): kind.displayName
        }
    }

    var symbol: String {
        switch self {
        case .weight: "scalemass"
        case .record(.life): "camera"
        case .record(.vaccine): "syringe"
        case .record(.internalDeworming), .record(.externalDeworming): "shield.lefthalf.filled"
        case .record(.medicalVisit): "cross.fill"
        case .record(.medication): "pills"
        case .record(.custom): "pencil"
        case .record(let kind): kind.symbol
        }
    }

    /// Everything this species can log, in the order it is offered.
    static func all(for species: PetSpecies) -> [Self] {
        let kinds: [RecordKind] = species == .bird
            ? RecordKind.birdCareCases + [.medicalVisit, .medication, .custom]
            : [.externalDeworming, .internalDeworming, .bathGrooming, .vaccine, .medicalVisit, .medication, .custom]
        return [.weight, .photo] + kinds.map(Self.record)
    }

    static func defaults(for species: PetSpecies) -> [Self] {
        [.weight, .photo, .record(species == .bird ? .cageCleaning : .externalDeworming)]
    }

    /// The three things logged by hand most often in the last 90 days. Records
    /// a reminder wrote do not count: those are ticked off in the list above.
    static func frequent(
        for pet: Pet,
        records: [HealthRecord],
        now: Date = Date(),
        calendar: Calendar = .current
    ) -> [Self] {
        let start = calendar.date(byAdding: .day, value: -90, to: now) ?? now
        let isRecent = { (date: Date) in date >= start && date <= now }
        let available = all(for: pet.species)
        var counts: [Self: Int] = [:]
        counts[.weight] = (pet.weightEntries ?? []).filter { isRecent($0.measuredAt) }.count
        for record in records where isRecent(record.occurredAt)
            && record.notes != HealthRecord.reminderCompletionNoteMarker {
            counts[.record(record.kind), default: 0] += 1
        }

        let defaults = defaults(for: pet.species)
        func rank(_ kind: Self) -> Int {
            defaults.firstIndex(of: kind) ?? defaults.count + (available.firstIndex(of: kind) ?? 0)
        }
        let used = available
            .filter { (counts[$0] ?? 0) > 0 }
            .sorted { (-counts[$0]!, rank($0)) < (-counts[$1]!, rank($1)) }
        return Array((used + defaults.filter { !used.contains($0) }).prefix(3))
    }
}
